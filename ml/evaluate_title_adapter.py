"""Compares Qwen3 4B with and without the outline title adapter, and installs the adapter.

Test data: `SearchEvaluationCorpus.json`, from which nothing is learned. Its notes are cut into
parts like the training notes; the teacher writes the parts' summaries (what the app's summary
would hold), and both variants of the student name the parts from summary and quote only, with
the request the app sends (`outline_titles.prompt`).

Measured per variant:
- usable: the app would take the answer (every part one usable, distinct title)
- generic: titles made only of words like "Besprechung" or "Update"
- grounded: titles with a word of their part
- words: mean words per title
- preferred: the teacher compares both answers for the same note without knowing which is
  which (order random), "A", "B" or "same"; the share of the adapter's wins among decisions.

`--install` copies the adapter into the app (Sources/NotifyAILanguageModels/Adapters) only if
it is at least as usable as the base model, less generic, and preferred in most decisions.

    ml/run-light.sh -- ml/.venv/bin/python ml/evaluate_title_adapter.py [--install]
"""

import argparse
import json
import random
import shutil
from pathlib import Path

import build_title_dataset as dataset
import common
import outline_titles
import train_title_adapter as training
import tracking

ML = Path(__file__).resolve().parent
INSTALL = ML.parent / "Packages" / "NotifyAIKit" / "Sources" / "NotifyAILanguageModels" / "Adapters" / "outline-titles-qwen3-4b"
REPORT = ML / "artifacts" / "title-evaluation.json"

JUDGE_INSTRUCTIONS = """\
You compare two lists of titles for the parts of a conversation, shown on a timeline. A good \
title names what the part is about, specifically (names, products, numbers), in two to five \
words, in the language of the conversation, without generic words, and different from the \
other titles. You get the parts and the lists A and B. Answer with one word: A, B or same."""


def generate(model, tokenizer, system: str, user: str, max_tokens: int) -> str:
    from mlx_lm import generate as mlx_generate
    from mlx_lm.sample_utils import make_sampler

    messages = [{"role": "system", "content": system}, {"role": "user", "content": user}]
    prompt = tokenizer.apply_chat_template(messages, add_generation_prompt=True, tokenize=False,
                                           enable_thinking=False)
    return mlx_generate(model, tokenizer, prompt=prompt, max_tokens=max_tokens, sampler=make_sampler(temp=0.0))


def test_cases(seed: int) -> list[dict]:
    """The evaluation notes cut into parts, with the teacher's summaries, cached like training."""
    notes = json.loads(common.EVALUATION_CORPUS.read_text())["notes"]
    rng = random.Random(seed)
    cases = []
    session = dataset.TeacherSession()
    for note in notes:
        language = note.get("language", "de")
        parts = dataset.split_parts(note["sentences"], rng)
        accepted, _ = session.entries(parts, language)
        if accepted:
            cases.append({"note": note["id"], "language": language, "parts": parts, "entries": accepted})
    return cases


def metrics(answers: list[list[str] | None], cases: list[dict]) -> dict:
    usable = [a for a in answers if a]
    titles = [(t, " ".join(part), case["language"]) for a, case in zip(answers, cases) if a
              for t, part in zip(a, case["parts"])]
    return {
        "usable": round(len(usable) / len(cases), 3),
        "generic": round(sum(outline_titles.is_generic(t, lang) for t, _, lang in titles) / max(1, len(titles)), 3),
        "grounded": round(sum(outline_titles.grounded(t, src) for t, src, _ in titles) / max(1, len(titles)), 3),
        "words": round(sum(len(t.split()) for t, _, _ in titles) / max(1, len(titles)), 2),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--install", action="store_true", help="Copy the adapter into the app if it is better.")
    parser.add_argument("--seed", type=int, default=11)
    args = parser.parse_args()

    adapter_weights = training.ADAPTER / "adapters.safetensors"
    if not adapter_weights.exists():
        raise SystemExit("No adapter: run ml/train_title_adapter.py first.")
    data = [common.EVALUATION_CORPUS, outline_titles.SPEC_PATH, adapter_weights]
    with tracking.run("evaluate-title-adapter", params=vars(args), data=data) as run:
        from mlx_lm import load

        cases = test_cases(args.seed)
        requests = [outline_titles.prompt(case["entries"], case["language"]) for case in cases]

        answers = {}
        raw = {}
        for variant, adapter_path in (("base", None), ("adapter", str(training.ADAPTER))):
            model, tokenizer = load(training.base_model_path(), adapter_path=adapter_path)
            raw[variant] = [generate(model, tokenizer, outline_titles.INSTRUCTIONS, request, 200) for request in requests]
            answers[variant] = [outline_titles.titles(text, len(case["parts"])) for text, case in zip(raw[variant], cases)]
            del model

        teacher = dataset.Teacher()
        rng = random.Random(args.seed)
        wins = losses = ties = 0
        for index, case in enumerate(cases):
            base, adapted = answers["base"][index], answers["adapter"][index]
            if not base or not adapted:
                # An unusable answer loses: the app would not show it.
                wins += bool(adapted) and not base
                losses += bool(base) and not adapted
                continue
            flipped = rng.random() < 0.5
            first, second = (adapted, base) if flipped else (base, adapted)
            parts = "\n".join(f"Part {n}: {' '.join(p)}" for n, p in enumerate(case["parts"], start=1))
            question = (f"Language: {outline_titles.LANGUAGE_NAMES[case['language']]}\n\n{parts}\n\n"
                        f"A:\n{outline_titles.answer(first)}\n\nB:\n{outline_titles.answer(second)}")
            verdict = generate(teacher.model, teacher.tokenizer, JUDGE_INSTRUCTIONS, question, 5).strip().lower()
            if verdict.startswith("same") or verdict[:1] not in ("a", "b"):
                ties += 1
            elif (verdict[:1] == "a") == flipped:
                wins += 1
            else:
                losses += 1
        del teacher

        result = {variant: metrics(answers[variant], cases) for variant in answers}
        decided = wins + losses
        result["preferred"] = round(wins / decided, 3) if decided else None
        result["decisions"] = {"adapter": wins, "base": losses, "same": ties}
        result["cases"] = len(cases)
        for variant in ("base", "adapter"):
            for name, value in result[variant].items():
                run.metric(f"{variant}_{name}", value)
        run.metric("adapter_preferred", result["preferred"])
        REPORT.write_text(json.dumps({
            "result": result,
            "examples": [{"note": c["note"], "request": r, "base": b, "adapter": a}
                         for c, r, b, a in zip(cases, requests, raw["base"], raw["adapter"])],
        }, ensure_ascii=False, indent=2))
        print(json.dumps(result, indent=2))

        better = (result["adapter"]["usable"] >= result["base"]["usable"]
                  and result["adapter"]["generic"] <= result["base"]["generic"]
                  and (result["preferred"] or 0) > 0.5)
        run.note(f"better than the base model: {better}")
        if args.install:
            if not better:
                raise SystemExit("Not installed: the adapter is not better than the base model (see above).")
            INSTALL.mkdir(parents=True, exist_ok=True)
            for name in ("adapter_config.json", "adapters.safetensors"):
                shutil.copy2(training.ADAPTER / name, INSTALL / name)
            print(f"Installed into {INSTALL}")


if __name__ == "__main__":
    main()
