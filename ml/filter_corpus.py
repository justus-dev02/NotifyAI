"""Marks generated questions that are too vague to learn from (round-trip consistency).

The language model sometimes writes questions any note could answer ("Wann fand die Sitzung
statt?"). A question is kept (`consistent: true`) if its own note is among the ten best of
the whole corpus by full text (BM25) or by the base embedding model; both are only lenient
first filters, so the questions the base model gets wrong stay in as long as full text finds
them, and the other way round. Questions no note answers are not checked.

    python ml/filter_corpus.py
"""

import json
import math
import re
from collections import Counter

import numpy as np
from sentence_transformers import SentenceTransformer

import common

TOP = 10


def words(text: str) -> list[str]:
    return [w for w in re.findall(r"\w+", text.lower()) if len(w) > 2]


class BM25:
    def __init__(self, documents: list[list[str]], k1: float = 1.2, b: float = 0.75):
        self.documents = [Counter(d) for d in documents]
        self.lengths = [len(d) for d in documents]
        self.average = sum(self.lengths) / len(documents)
        frequency = Counter(w for d in self.documents for w in d)
        n = len(documents)
        self.idf = {w: math.log(1 + (n - f + 0.5) / (f + 0.5)) for w, f in frequency.items()}
        self.k1, self.b = k1, b

    def scores(self, query: list[str]) -> np.ndarray:
        result = np.zeros(len(self.documents))
        for i, (document, length) in enumerate(zip(self.documents, self.lengths)):
            for w in query:
                tf = document.get(w, 0)
                if tf:
                    result[i] += self.idf[w] * tf * (self.k1 + 1) / (tf + self.k1 * (1 - self.b + self.b * length / self.average))
        return result


def main() -> None:
    corpus = json.loads(common.SYNTHETIC_CORPUS.read_text())
    notes = corpus["notes"]
    position = {note["id"]: i for i, note in enumerate(notes)}
    bm25 = BM25([words(" ".join([n["title"]] + n["sentences"])) for n in notes])

    model = SentenceTransformer(common.BASE_MODEL, device="cpu")
    windows = [(i, text) for i, note in enumerate(notes) for text, _ in common.windows(note["sentences"])]
    window_vectors = model.encode([common.PASSAGE_PREFIX + t for _, t in windows], normalize_embeddings=True, batch_size=64)
    owners = np.array([i for i, _ in windows])

    answerable = [q for q in corpus["queries"] if q["relevant"]]
    query_vectors = model.encode([common.QUERY_PREFIX + q["text"] for q in answerable], normalize_embeddings=True, batch_size=64)
    kept = Counter()
    for query, vector in zip(answerable, query_vectors):
        target = position[query["relevant"][0]]
        lexical_rank = int((bm25.scores(words(query["text"])) > bm25.scores(words(query["text"]))[target]).sum())
        similarities = window_vectors @ vector
        note_scores = np.full(len(notes), -1.0)
        np.maximum.at(note_scores, owners, similarities)
        semantic_rank = int((note_scores > note_scores[target]).sum())
        query["consistent"] = lexical_rank < TOP or semantic_rank < TOP
        kept[(query["kind"], query["consistent"])] += 1

    common.SYNTHETIC_CORPUS.write_text(json.dumps(corpus, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
    for kind in ("lexical", "paraphrase", "crosslingual"):
        total = kept[(kind, True)] + kept[(kind, False)]
        print(f"{kind}: {kept[(kind, True)]} of {total} kept")


if __name__ == "__main__":
    main()
