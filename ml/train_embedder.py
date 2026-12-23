"""Fine-tunes the trimmed multilingual-e5-small on synthetic questions about transcripts.

Contrastive learning (InfoNCE, as sentence-transformers' MultipleNegativesRankingLoss): each
question is pulled towards a window of its note that contains the answering sentence and
pushed away from every other window in the batch, including one hard negative per question:
a window of another project the base model ranks high. Windows of the question's own project
are masked out of its negatives: notes of one project share facts, so they may answer it too.

Data: SyntheticTrainingCorpus.json, questions that passed ml/filter_corpus.py, split by
project. The model of the epoch with the best mean reciprocal rank on the validation
projects is kept. SearchEvaluationCorpus.json is never seen.

    python ml/train_embedder.py                     # writes ml/artifacts/e5-small-latin-notifyai
"""

import argparse
import json
import math
import random
from pathlib import Path

import numpy as np
import torch
from sentence_transformers import SentenceTransformer

import common
import tracking


def device() -> str:
    return "mps" if torch.backends.mps.is_available() else "cpu"


def note_windows(corpus: dict, split: str) -> tuple[list[dict], list[str], list[int], list[set[int]]]:
    notes = [n for n in corpus["notes"] if n["split"] == split]
    texts, owners, covered = [], [], []
    for i, note in enumerate(notes):
        for text, sentences in common.windows(note["sentences"]):
            texts.append(text)
            owners.append(i)
            covered.append(sentences)
    return notes, texts, owners, covered


def training_queries(corpus: dict, split: str) -> list[dict]:
    return [q for q in corpus["queries"] if q["split"] == split and q["relevant"] and q.get("consistent", True)]


@torch.no_grad()
def encode(model: SentenceTransformer, texts: list[str], prefix: str) -> np.ndarray:
    return model.encode([prefix + t for t in texts], normalize_embeddings=True, batch_size=64, convert_to_numpy=True)


@torch.no_grad()
def retrieval(model: SentenceTransformer, notes: list[dict], texts: list[str], owners: list[int], queries: list[dict]) -> dict:
    """Recall@1 and MRR of the notes ranked by their best window, as the app ranks them."""
    position = {n["id"]: i for i, n in enumerate(notes)}
    windows = encode(model, texts, common.PASSAGE_PREFIX)
    vectors = encode(model, [q["text"] for q in queries], common.QUERY_PREFIX)
    owners_array = np.array(owners)
    recall, mrr = 0.0, 0.0
    for query, vector in zip(queries, vectors):
        scores = np.full(len(notes), -2.0)
        np.maximum.at(scores, owners_array, windows @ vector)
        rank = int((scores > scores[position[query["relevant"][0]]]).sum())
        recall += rank == 0
        mrr += 1 / (rank + 1)
    return {"recallAt1": recall / len(queries), "mrr": mrr / len(queries)}


def triples(model: SentenceTransformer, corpus: dict, rng: random.Random) -> list[tuple[str, str, str, str, str]]:
    """(question, positive window, hard negative window, project of both, project of the negative)."""
    notes, texts, owners, covered = note_windows(corpus, "train")
    position = {n["id"]: i for i, n in enumerate(notes)}
    queries = training_queries(corpus, "train")
    windows = encode(model, texts, common.PASSAGE_PREFIX)
    vectors = encode(model, [q["text"] for q in queries], common.QUERY_PREFIX)
    result = []
    for query, vector in zip(queries, vectors):
        note = position[query["relevant"][0]]
        project = notes[note]["project"]
        sentence = query.get("sentence")
        positives = [w for w, (o, c) in enumerate(zip(owners, covered)) if o == note and (sentence is None or sentence in c)]
        if not positives:
            continue
        ranked = np.argsort(-(windows @ vector))
        # Among the five best windows of other projects, to avoid the very best, which is
        # more often a window that answers too.
        others = [w for w in ranked[:60] if notes[owners[w]]["project"] != project][:5]
        negative = rng.choice(others) if others else rng.randrange(len(texts))
        result.append((query["text"], texts[rng.choice(positives)], texts[negative], project, notes[owners[negative]]["project"]))
    return result


def embed(model: SentenceTransformer, texts: list[str]) -> torch.Tensor:
    features = model.tokenize(texts)
    # Newer sentence-transformers versions add entries that are no tensors.
    features = {k: v.to(model.device) if isinstance(v, torch.Tensor) else v for k, v in features.items()}
    return model(features)["sentence_embedding"]


def train(args: argparse.Namespace) -> None:
    """Trains and records the run: parameters, data hashes and the validation MRR before and after."""
    params = {key: str(value) for key, value in vars(args).items()}
    data = [common.SYNTHETIC_CORPUS, common.EVALUATION_CORPUS]
    with tracking.run("train-embedder", params=params, data=data) as record:
        before, after = _train(args)
        record.metric("validation_mrr_before", before)
        record.metric("validation_mrr_after", after)


def _train(args: argparse.Namespace) -> tuple[float, float]:
    random.seed(args.seed)
    np.random.seed(args.seed)
    torch.manual_seed(args.seed)
    rng = random.Random(args.seed)
    corpus = json.loads(common.SYNTHETIC_CORPUS.read_text())
    model = SentenceTransformer(str(args.base), device=device())
    model.max_seq_length = 128

    notes, texts, owners, _ = note_windows(corpus, "validation")
    validation = training_queries(corpus, "validation")
    history = [{"epoch": 0, **retrieval(model, notes, texts, owners, validation)}]
    print("before:", history[-1])

    data = triples(model, corpus, rng)
    steps = args.epochs * math.ceil(len(data) / args.batch)
    optimizer = torch.optim.AdamW(model.parameters(), lr=args.learning_rate, weight_decay=0.01)
    warmup = max(1, int(0.1 * steps))
    scheduler = torch.optim.lr_scheduler.LambdaLR(optimizer, lambda s: min((s + 1) / warmup, max(0.0, (steps - s) / max(1, steps - warmup))))
    best, best_state = history[-1]["mrr"], None
    for epoch in range(1, args.epochs + 1):
        model.train()
        rng.shuffle(data)
        losses = []
        for start in range(0, len(data), args.batch):
            batch = data[start:start + args.batch]
            queries = embed(model, [common.QUERY_PREFIX + t[0] for t in batch])
            candidates = embed(model, [common.PASSAGE_PREFIX + t[1] for t in batch] + [common.PASSAGE_PREFIX + t[2] for t in batch])
            logits = args.scale * queries @ candidates.T
            # A window of the question's own project is no negative, except its positive.
            projects = [t[3] for t in batch]
            window_projects = projects + [t[4] for t in batch]
            mask = torch.tensor([[window_projects[j] == projects[i] and j != i for j in range(2 * len(batch))] for i in range(len(batch))],
                                device=logits.device)
            logits = logits.masked_fill(mask, float("-inf"))
            loss = torch.nn.functional.cross_entropy(logits, torch.arange(len(batch), device=logits.device))
            optimizer.zero_grad()
            loss.backward()
            optimizer.step()
            scheduler.step()
            losses.append(loss.item())
        model.eval()
        history.append({"epoch": epoch, "loss": float(np.mean(losses)), **retrieval(model, notes, texts, owners, validation)})
        print(history[-1])
        if history[-1]["mrr"] > best:
            best = history[-1]["mrr"]
            best_state = {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}

    if best_state is not None:
        model.load_state_dict(best_state)
    args.output.mkdir(parents=True, exist_ok=True)
    model.save(str(args.output))
    (args.output / "training.json").write_text(json.dumps({
        "base": str(args.base.name), "triples": len(data), "epochs": args.epochs, "batch": args.batch,
        "learningRate": args.learning_rate, "scale": args.scale, "seed": args.seed, "history": history,
    }, indent=2))
    print(f"best validation MRR {best:.3f} -> {args.output}")
    return history[0]["mrr"], best


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--base", type=Path, default=common.ARTIFACTS / "e5-small-latin")
    parser.add_argument("--output", type=Path, default=common.ARTIFACTS / "e5-small-latin-notifyai")
    parser.add_argument("--epochs", type=int, default=3)
    parser.add_argument("--batch", type=int, default=32)
    parser.add_argument("--learning-rate", type=float, default=2e-5)
    # 1 / temperature, as MultipleNegativesRankingLoss.
    parser.add_argument("--scale", type=float, default=20.0)
    parser.add_argument("--seed", type=int, default=2026)
    train(parser.parse_args())


if __name__ == "__main__":
    main()
