"""Builds the training data of the outline title adapter (ml/README.md, "Verlauf-Titel").

Every note of `SyntheticTrainingCorpus.json` is cut into consecutive parts, as the summary's
outline ("Verlauf") cuts a text. A larger teacher model (Qwen3 8B) reads the full sentences
of every part and writes what the app has at that point, one summary sentence per part,
and the title the part should get. The student (Qwen3 4B with the adapter) later sees only
what the app sends: summary and quote (`outline_titles.prompt`). The quote is the start of the
part, as the summarizer quotes it.

Teacher answers pass the app's own rules (`outline_titles.titles`) and three more: no generic
title, at least one word taken from the part, a summary at all. A note whose answer
fails is asked once more at a higher temperature, then left out; the run records how many.

The corpus split is kept: train → train.jsonl, validation → valid.jsonl. The test set is
`SearchEvaluationCorpus.json`, from which nothing is learned (evaluate_title_adapter.py).

    ml/run-light.sh -- ml/.venv/bin/python ml/build_title_dataset.py
"""

import argparse
import json
import random
import re
import time
from pathlib import Path

import common  # noqa: F401  (sets HF_HOME inside the repository)
import outline_titles
import tracking

ML = Path(__file__).resolve().parent
OUT = ML / "artifacts" / "title-dataset"
CACHE = ML / "artifacts" / "title-teacher-cache"

TEACHER = "mlx-community/Qwen3-8B-4bit"
TEACHER_REVISION = "545dc4251c05440727734bcd94334791f6ab0192"

TEACHER_INSTRUCTIONS = """\
You prepare the timeline of a conversation or document. You get its parts, in order, each \
with its full sentences. For every part write, in the language given:
- "summary": exactly one sentence of at most 30 words with the concrete content or outcome \
of the part: names, numbers, what was agreed or left open. Like a careful note taker, nothing \
that is not in the part.
- "title": a title of two to five words naming the subject of the part, with the names, \
products or numbers that identify it, so that a reader finds the part on the timeline. \
Good: "Hallenmiete ab 2028", "Budget der Herbstkampagne", "Starttermin 3. November". \
Bad: "Lukas Hallenzeit" (a person is not a subject), "Mietvertrag Wiederholung" (says nothing \
new), "Diskussion Finanzen" (generic). No full sentence. Every title is different.
Answer with JSON only: {"parts": [{"summary": "...", "title": "..."}, ...]}, one entry per part."""


def split_parts(sentences: list[str], rng: random.Random) -> list[list[str]]:
    """Consecutive parts of 1 to 4 sentences, 2 to 6 parts, as the app's outline has."""
    n = len(sentences)
    count = max(2, min(6, rng.randint(max(2, n // 4), max(2, n // 2))))
    count = min(count, n)
    cuts = sorted(rng.sample(range(1, n), count - 1))
    bounds = [0, *cuts, n]
    return [sentences[a:b] for a, b in zip(bounds, bounds[1:])]


def quote_of(part: list[str]) -> str:
    """The first sentence, at most 15 words: what the summarizer copies as the quote."""
    return " ".join(part[0].split()[:15])


def teacher_request(parts: list[list[str]], language: str) -> str:
    lines = [f"Language: {outline_titles.LANGUAGE_NAMES[language]}"]
    for number, part in enumerate(parts, start=1):
        lines += ["", f"Part {number}", " ".join(part)]
    return "\n".join(lines)


def parse_teacher(text: str, parts: list[list[str]], language: str) -> list[dict] | None:
    text = re.sub(r"<think>[\s\S]*?</think>", "", text).strip()
    match = re.search(r"\{[\s\S]*\}", text)
    if not match:
        return reject("no json")
    try:
        entries = json.loads(match.group(0))["parts"]
    except (json.JSONDecodeError, KeyError, TypeError):
        return reject("no json")
    if not isinstance(entries, list) or len(entries) != len(parts):
        return reject("part count")
    result = []
    for entry, part in zip(entries, parts):
        if not isinstance(entry, dict):
            return None
        summary = str(entry.get("summary", "")).strip()
        title = str(entry.get("title", "")).strip()
        source = " ".join(part)
        # Long summaries are fine: the request shortens them as the app does.
        if not summary:
            return reject("summary")
        if outline_titles.is_generic(title, language):
            return reject(f"generic: {title}")
        if not outline_titles.grounded(title, source):
            return reject(f"not grounded: {title}")
        result.append({"summary": summary, "quote": quote_of(part), "title": title})
    # The app's rules: usable, distinct, and they read back unchanged.
    titles = [r["title"] for r in result]
    if outline_titles.titles(outline_titles.answer(titles), len(titles)) != titles:
        return reject(f"app rules: {titles}")
    return result


REJECTIONS: dict[str, int] = {}


def reject(reason: str) -> None:
    """Counts why answers were left out; `--verbose` prints every reason."""
    kind = reason.split(":")[0]
    REJECTIONS[kind] = REJECTIONS.get(kind, 0) + 1
    if VERBOSE:
        print("  rejected:", reason)
    return None


VERBOSE = False


class Teacher:
    def __init__(self):
        from huggingface_hub import snapshot_download
        from mlx_lm import load

        path = snapshot_download(TEACHER, revision=TEACHER_REVISION,
                                 allow_patterns=["*.safetensors", "*.json", "*.jinja", "*.txt"])
        self.model, self.tokenizer = load(path)

    def __call__(self, request: str, temperature: float) -> str:
        from mlx_lm import generate
        from mlx_lm.sample_utils import make_sampler

        messages = [{"role": "system", "content": TEACHER_INSTRUCTIONS},
                    {"role": "user", "content": request}]
        prompt = self.tokenizer.apply_chat_template(messages, add_generation_prompt=True,
                                                    tokenize=False, enable_thinking=False)
        return generate(self.model, self.tokenizer, prompt=prompt, max_tokens=900,
                        sampler=make_sampler(temp=temperature, top_p=0.9))


class TeacherSession:
    """Asks the teacher (loaded on first use) for the parts' summaries and titles."""

    def __init__(self):
        self.teacher = None

    def entries(self, parts: list[list[str]], language: str) -> tuple[list[dict] | None, int]:
        """The accepted answer and the attempt it took (0 or 1); `None` if both fail."""
        request = teacher_request(parts, language)
        for attempt, temperature in enumerate((0.0, 0.7)):
            # The instructions are part of the key: a new prompt asks again.
            key = f"{TEACHER}@{TEACHER_REVISION}|{temperature}|{TEACHER_INSTRUCTIONS}|{request}"

            def ask(request=request, temperature=temperature):
                self.teacher = self.teacher or Teacher()
                return self.teacher(request, temperature)

            accepted = parse_teacher(cached(key, ask), parts, language)
            if accepted:
                return accepted, attempt
        return None, 1


def cached(key: str, compute):
    """Teacher answers are cached per request, so an interrupted run continues."""
    import hashlib

    CACHE.mkdir(parents=True, exist_ok=True)
    path = CACHE / (hashlib.sha256(key.encode()).hexdigest()[:24] + ".txt")
    if path.exists():
        return path.read_text()
    value = compute()
    path.write_text(value)
    return value


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--variants", type=int, default=2, help="Different cuts per note (default 2).")
    parser.add_argument("--seed", type=int, default=7)
    parser.add_argument("--limit", type=int, default=0, help="Only the first N notes (for a quick check).")
    parser.add_argument("--verbose", action="store_true", help="Print why answers are left out.")
    args = parser.parse_args()
    global VERBOSE
    VERBOSE = args.verbose

    corpus = json.loads(common.SYNTHETIC_CORPUS.read_text())["notes"]
    if args.limit:
        corpus = corpus[: args.limit]
    params = {"teacher": TEACHER, "teacher_revision": TEACHER_REVISION, "teacher_instructions": TEACHER_INSTRUCTIONS, **vars(args)}
    with tracking.run("build-title-dataset", params=params, data=[common.SYNTHETIC_CORPUS, outline_titles.SPEC_PATH]) as run:
        session = TeacherSession()
        rng = random.Random(args.seed)
        rows = {"train": [], "validation": []}
        rejected = 0
        retried = 0
        started = time.time()
        for index, note in enumerate(corpus):
            for variant in range(args.variants):
                parts = split_parts(note["sentences"], rng)
                accepted, attempt = session.entries(parts, note["language"])
                retried += attempt if accepted else 0
                if not accepted:
                    rejected += 1
                    continue
                titles = [entry["title"] for entry in accepted]
                messages = [
                    {"role": "system", "content": outline_titles.INSTRUCTIONS},
                    {"role": "user", "content": outline_titles.prompt(accepted, note["language"])},
                    {"role": "assistant", "content": outline_titles.answer(titles)},
                ]
                rows[note["split"]].append({"messages": messages, "note": note["id"], "language": note["language"]})
            if (index + 1) % 10 == 0:
                print(f"{index + 1}/{len(corpus)} notes, {rejected} rejected, {time.time() - started:.0f} s", flush=True)

        OUT.mkdir(parents=True, exist_ok=True)
        for split, name in (("train", "train.jsonl"), ("validation", "valid.jsonl")):
            with (OUT / name).open("w") as handle:
                for row in rows[split]:
                    # mlx-lm reads only "messages"; the rest documents the row.
                    handle.write(json.dumps(row, ensure_ascii=False) + "\n")
        total = len(corpus) * args.variants
        run.metric("train_examples", len(rows["train"]))
        run.metric("validation_examples", len(rows["validation"]))
        run.metric("rejected_fraction", round(rejected / total, 3))
        run.metric("retried", retried)
        for kind, count in REJECTIONS.items():
            run.metric(f"rejected_answers_{kind.replace(' ', '_')}", count)
        print(f"train {len(rows['train'])}, validation {len(rows['validation'])}, rejected {rejected}/{total}")


if __name__ == "__main__":
    main()
