"""Paths and helpers shared by the scripts in ml/."""

import os
from pathlib import Path

ML = Path(__file__).resolve().parent
ROOT = ML.parent
ARTIFACTS = ML / "artifacts"
# Downloads stay inside the repository (ignored by git).
os.environ.setdefault("HF_HOME", str(ML / ".cache" / "hf"))
os.environ.setdefault("TQDM_DISABLE", "1")

BASE_MODEL = "intfloat/multilingual-e5-small"
SYNTHETIC_CORPUS = ROOT / "NotifyAITests" / "SyntheticTrainingCorpus.json"
EVALUATION_CORPUS = ROOT / "NotifyAITests" / "SearchEvaluationCorpus.json"
# The app embeds windows of this many words within passages (KnowledgeIndexBuilder).
WINDOW_WORDS = 25
PASSAGE_WORDS = 70
# Segments 10 s apart reach the passages' 60 s limit after 7 segments.
PASSAGE_SEGMENTS = 7
# e5 was trained with these prefixes; the app adds them too (CoreMLSentenceEmbedder).
QUERY_PREFIX = "query: "
PASSAGE_PREFIX = "passage: "


def _groups(units: list[str], target_words: int, max_units: int | None = None) -> list[list[int]]:
    """Consecutive units until `target_words`, overlapping by one unit (KnowledgeIndexBuilder)."""
    groups: list[list[int]] = []
    start = 0
    while start < len(units):
        end = start
        words = 0
        while end < len(units):
            words += len(units[end].split())
            end += 1
            if words >= target_words or (max_units is not None and end - start >= max_units):
                break
        groups.append(list(range(start, end)))
        start = end - 1 if end - start > 1 and end < len(units) else end
    return groups


def windows(sentences: list[str]) -> list[tuple[str, set[int]]]:
    """The windows the app embeds for a transcript, with the sentences each one covers.

    Like KnowledgeIndexBuilder for the corpora's transcripts (one segment every 10 s): passages
    of 70 words or 60 s (at most 7 segments), each split into windows of about 25 words; both
    overlap by one segment.
    """
    result: list[tuple[str, set[int]]] = []
    for passage in _groups(sentences, PASSAGE_WORDS, max_units=PASSAGE_SEGMENTS):
        units = [sentences[i] for i in passage]
        for window in _groups(units, WINDOW_WORDS):
            result.append((" ".join(units[i] for i in window), {passage[i] for i in window}))
    return result


def check_same_vectors(reference: str | Path, candidate: str | Path) -> None:
    """Fails unless both models embed sample sentences in Latin script alike."""
    from sentence_transformers import SentenceTransformer
    import numpy as np

    samples = [
        "query: Wie hoch ist das Budget der Herbstkampagne?",
        "passage: Das Budget liegt bei zwölftausend Euro, das ist schon freigegeben.",
        "passage: Le loyer est de 1 200 € par mois, charges comprises.",
        "query: ¿Cuándo empieza el festival?",
    ]
    a = SentenceTransformer(str(reference), device="cpu").encode(samples, normalize_embeddings=True)
    b = SentenceTransformer(str(candidate), device="cpu").encode(samples, normalize_embeddings=True)
    similarity = float(np.min(np.sum(a * b, axis=1)))
    print(f"lowest cosine between the models on samples: {similarity:.6f}")
    assert similarity > 0.9999, "trimming changed the vectors of Latin-script text"
