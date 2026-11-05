"""Writes the token ids of Hugging Face's tokenizer for texts the app embeds.

SentencePieceTokenizerParityTests compares the app's own tokenizer with them: every window
and question of the evaluation corpus, a sample of the synthetic one, and edge cases.

    python ml/export_tokenizer_fixture.py artifacts/e5-small-latin-notifyai
"""

import argparse
import json
from pathlib import Path

from transformers import PreTrainedTokenizerFast

import common

EDGE_CASES = [
    "", "   ", "Das  Budget\tliegt\nbei 12.000 €.", "Größe, Maße, Straße – „Anführungszeichen“ und ‚einfache‘.",
    "Ça coûte 1 200 € — n'est-ce pas ?", "¿Cuándo empieza el festival? ¡Mañana!", "Perché è così? Già.",
    "ﬁnal ① ½ ™ ＡＢＣ", "e-mail@example.com https://example.com/a?b=1", "Łukasz Żółć, Škoda, Øresund, Ærø",
    "😀 Emoji und 中文 und Ελληνικά", "x" * 300,
]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("model", type=Path)
    parser.add_argument("--output", type=Path, default=common.ROOT / "NotifyAITests" / "TokenizerParity.json")
    args = parser.parse_args()
    folder = args.model if args.model.is_absolute() else common.ML / args.model
    tokenizer = PreTrainedTokenizerFast(tokenizer_file=str(folder / "tokenizer.json"))

    hand = json.loads(common.EVALUATION_CORPUS.read_text())
    synthetic = json.loads(common.SYNTHETIC_CORPUS.read_text()) if common.SYNTHETIC_CORPUS.exists() else {"notes": [], "queries": []}
    texts = [common.PASSAGE_PREFIX + w for n in hand["notes"] for w, _ in common.windows(n["sentences"])]
    texts += [common.QUERY_PREFIX + q["text"] for q in hand["queries"]]
    texts += [common.PASSAGE_PREFIX + w for n in synthetic["notes"][::7] for w, _ in common.windows(n["sentences"])]
    texts += [common.QUERY_PREFIX + q["text"] for q in synthetic["queries"][::9]]
    texts += [common.PASSAGE_PREFIX + t for t in EDGE_CASES]
    cases = [{"text": t, "ids": tokenizer(t, truncation=True, max_length=256)["input_ids"]} for t in texts]
    args.output.write_text(json.dumps({"model": folder.name, "maximumLength": 256, "cases": cases}, ensure_ascii=False) + "\n")
    print(f"{len(cases)} cases -> {args.output}")


if __name__ == "__main__":
    main()
