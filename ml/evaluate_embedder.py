"""Ranks notes by meaning vectors alone and compares embedding models.

Each note is scored by its best window, as the app does (25-word windows); no full text, no
learned decision. This isolates what fine-tuning changes in the vectors. The app's complete
search with each model is measured in Swift (RelevanceTrainingTests, docs/Quality.md).

    python ml/evaluate_embedder.py intfloat/multilingual-e5-small artifacts/e5-small-latin artifacts/e5-small-latin-notifyai
    python ml/evaluate_embedder.py --coreml artifacts/e5-small-latin-notifyai-coreml
"""

import argparse
import json
import time
from pathlib import Path

import numpy as np
from sentence_transformers import SentenceTransformer

import common


def evaluation_sets() -> dict[str, tuple[list[dict], list[dict]]]:
    hand = json.loads(common.EVALUATION_CORPUS.read_text())
    synthetic = json.loads(common.SYNTHETIC_CORPUS.read_text())
    validation_notes = [n for n in synthetic["notes"] if n["split"] == "validation"]
    validation_queries = [q for q in synthetic["queries"] if q["split"] == "validation" and q["relevant"] and q.get("consistent", True)]
    return {"hand-labeled": (hand["notes"], hand["queries"]), "synthetic validation": (validation_notes, validation_queries)}


def rank_metrics(encode, notes: list[dict], queries: list[dict]) -> dict[str, dict[str, float]]:
    texts, owners = [], []
    for i, note in enumerate(notes):
        for text, _ in common.windows(note["sentences"]):
            texts.append(text)
            owners.append(i)
    windows = encode(texts, common.PASSAGE_PREFIX)
    position = {n["id"]: i for i, n in enumerate(notes)}
    owners_array = np.array(owners)
    results: dict[str, list[int]] = {}
    answerable = [q for q in queries if q["relevant"]]
    vectors = encode([q["text"] for q in answerable], common.QUERY_PREFIX)
    for query, vector in zip(answerable, vectors):
        scores = np.full(len(notes), -2.0)
        np.maximum.at(scores, owners_array, windows @ vector)
        best = max(scores[position[r]] for r in query["relevant"])
        results.setdefault(query["kind"], []).append(int((scores > best).sum()))
    return {kind: {"R@1": np.mean([r == 0 for r in ranks]), "R@3": np.mean([r < 3 for r in ranks]), "MRR": np.mean([1 / (r + 1) for r in ranks]),
                   "n": len(ranks)} for kind, ranks in sorted(results.items())}


def sentence_transformers_encoder(name: str):
    path = common.ML / name
    model = SentenceTransformer(str(path) if path.exists() else name, device="cpu")
    return lambda texts, prefix: model.encode([prefix + t for t in texts], normalize_embeddings=True, batch_size=64)


def coreml_encoder(folder: Path, variant: str):
    import coremltools as ct
    from transformers import PreTrainedTokenizerFast

    manifest = json.loads((folder / "manifest.json").read_text())
    tokenizer = PreTrainedTokenizerFast(tokenizer_file=str(common.ML / "artifacts" / manifest["model"] / "tokenizer.json"))
    model = ct.models.MLModel(str(folder / f"{variant}.mlpackage"))
    lengths = manifest["lengths"]
    timings = []

    def encode(texts, prefix):
        vectors = []
        for text in texts:
            ids = tokenizer(prefix + text, truncation=True, max_length=lengths[-1])["input_ids"]
            length = next(n for n in lengths if n >= len(ids))
            padded = np.full((1, length), manifest["paddingID"], dtype=np.int32)
            mask = np.zeros((1, length), dtype=np.int32)
            padded[0, :len(ids)], mask[0, :len(ids)] = ids, 1
            start = time.perf_counter()
            vectors.append(model.predict({"input_ids": padded, "attention_mask": mask})["embedding"][0])
            timings.append(time.perf_counter() - start)
        return np.array(vectors)

    return encode


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("models", nargs="*", default=[common.BASE_MODEL, "artifacts/e5-small-latin", "artifacts/e5-small-latin-notifyai"])
    parser.add_argument("--coreml", type=Path, help="A folder written by convert_coreml.py; evaluates each variant")
    parser.add_argument("--output", type=Path, default=common.ML / "results" / "embedding-retrieval.md")
    args = parser.parse_args()

    encoders = [(name, sentence_transformers_encoder(name)) for name in args.models]
    if args.coreml:
        folder = args.coreml if args.coreml.is_absolute() else common.ML / args.coreml
        encoders += [(f"{folder.name}/{v}", coreml_encoder(folder, v)) for v in ("float16", "int8", "palettized4")]

    lines = ["# Meaning vectors alone", "", "Notes ranked by their best 25-word window (ml/evaluate_embedder.py). "
             "Recall@1 / Recall@3 / MRR per kind of question.", ""]
    for set_name, (notes, queries) in evaluation_sets().items():
        lines += [f"## {set_name} ({len(notes)} notes)", "", "| model | " + " | ".join(["lexical", "paraphrase", "crosslingual"]) + " |", "|---|---|---|---|"]
        for name, encode in encoders:
            metrics = rank_metrics(encode, notes, queries)
            cells = [f"{m['R@1']:.2f} / {m['R@3']:.2f} / {m['MRR']:.2f} (n={m['n']})" if (m := metrics.get(k)) else "–"
                     for k in ("lexical", "paraphrase", "crosslingual")]
            lines.append(f"| {name} | " + " | ".join(cells) + " |")
            print(set_name, name, cells)
        lines.append("")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text("\n".join(lines))
    print(f"-> {args.output}")


if __name__ == "__main__":
    main()
