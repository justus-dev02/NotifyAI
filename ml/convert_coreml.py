"""Converts a sentence-transformers model to Core ML for the app, in three precisions.

The Core ML model takes token ids and an attention mask (1 x n, n one of 16, 32, 64, 128, 256)
and returns the mean of the token vectors, normalized: the vector the app compares. The app
tokenizes on its own (SentencePieceTokenizer.swift) with `vocabulary.bin` written here.

Variants, each compared with the PyTorch model on sample windows (lowest cosine):
- float16: Core ML's default precision.
- int8: weights quantized linearly per output channel.
- palettized4: weights clustered into 16 values per group of 16 channels (4 bits each).

    python ml/convert_coreml.py artifacts/e5-small-latin-notifyai
"""

import argparse
import json
import shutil
import struct
import time
from pathlib import Path

import coremltools as ct
import coremltools.optimize.coreml as cto
import numpy as np
import torch
from sentence_transformers import SentenceTransformer

import common

LENGTHS = [16, 32, 64, 128, 256]


class Pooled(torch.nn.Module):
    """The encoder with mean pooling and normalization, as sentence-transformers computes it."""

    def __init__(self, encoder: torch.nn.Module):
        super().__init__()
        self.encoder = encoder

    def forward(self, input_ids: torch.Tensor, attention_mask: torch.Tensor) -> torch.Tensor:
        # The layers are called one by one with an additive mask: the mask helpers of
        # transformers 5 use operations Core ML cannot convert.
        tokens = self.encoder.embeddings(input_ids=input_ids, token_type_ids=torch.zeros_like(input_ids))
        additive = (1.0 - attention_mask[:, None, None, :].to(tokens.dtype)) * -10_000.0
        for layer in self.encoder.encoder.layer:
            tokens = layer(tokens, attention_mask=additive)
            if isinstance(tokens, tuple):
                tokens = tokens[0]
        mask = attention_mask.unsqueeze(-1).to(tokens.dtype)
        mean = (tokens * mask).sum(dim=1) / mask.sum(dim=1).clamp(min=1)
        return torch.nn.functional.normalize(mean, dim=-1)


def write_vocabulary(tokenizer, path: Path) -> dict:
    """The Unigram pieces and scores in id order, little endian:
    UInt32 count, then per piece Float32 score, UInt16 byte length, UTF-8 bytes."""
    state = json.loads(tokenizer.backend_tokenizer.to_str())
    pieces = state["model"]["vocab"]
    with path.open("wb") as file:
        file.write(struct.pack("<I", len(pieces)))
        for piece, score in pieces:
            encoded = piece.encode("utf-8")
            file.write(struct.pack("<fH", score, len(encoded)))
            file.write(encoded)
    return {
        "unknownID": state["model"]["unk_id"],
        "beginID": tokenizer.convert_tokens_to_ids("<s>"),
        "endID": tokenizer.convert_tokens_to_ids("</s>"),
        "paddingID": tokenizer.pad_token_id,
    }


def sample_windows(limit: int = 64) -> list[str]:
    corpus = json.loads(common.EVALUATION_CORPUS.read_text())
    texts = [common.PASSAGE_PREFIX + text for note in corpus["notes"] for text, _ in common.windows(note["sentences"])]
    texts += [common.QUERY_PREFIX + query["text"] for query in corpus["queries"]]
    return texts[:limit]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("model", type=Path)
    parser.add_argument("--output", type=Path, help="Folder for the .mlpackage files (default: <model>-coreml)")
    args = parser.parse_args()
    model_dir = args.model if args.model.is_absolute() else common.ML / args.model
    output = args.output or model_dir.with_name(model_dir.name + "-coreml")
    shutil.rmtree(output, ignore_errors=True)
    output.mkdir(parents=True)

    sentence_model = SentenceTransformer(str(model_dir), device="cpu")
    tokenizer = sentence_model.tokenizer
    encoder = sentence_model[0].auto_model.eval()
    encoder.config._attn_implementation = "eager"
    pooled = Pooled(encoder).eval()
    example = tokenizer(["passage: Das Budget liegt bei zwölftausend Euro."], padding="max_length", max_length=64, return_tensors="pt")
    ids, mask = example["input_ids"].to(torch.int32), example["attention_mask"].to(torch.int32)
    with torch.no_grad():
        difference = 1 - float((pooled(ids, mask) * torch.tensor(sentence_model.encode(["passage: Das Budget liegt bei zwölftausend Euro."]))).sum())
    assert difference < 1e-5, f"the traced module differs from sentence-transformers by {difference}"
    traced = torch.jit.trace(pooled, (ids, mask), strict=False)

    shape = ct.EnumeratedShapes(shapes=[[1, n] for n in LENGTHS], default=[1, 64])
    float16 = ct.convert(
        traced,
        inputs=[ct.TensorType(name="input_ids", shape=shape, dtype=np.int32), ct.TensorType(name="attention_mask", shape=shape, dtype=np.int32)],
        outputs=[ct.TensorType(name="embedding", dtype=np.float32)],
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.macOS15,
        compute_precision=ct.precision.FLOAT16,
    )
    variants = {
        "float16": float16,
        "int8": cto.linear_quantize_weights(
            float16, cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8", granularity="per_channel"))
        ),
        "palettized4": cto.palettize_weights(
            float16, cto.OptimizationConfig(global_config=cto.OpPalettizerConfig(nbits=4, granularity="per_grouped_channel", group_size=16))
        ),
    }

    special = write_vocabulary(tokenizer, output / "vocabulary.bin")
    texts = sample_windows()
    reference = sentence_model.encode(texts, normalize_embeddings=True)
    report = {}
    for name, mlmodel in variants.items():
        mlmodel.short_description = f"{model_dir.name} ({name}): normalized mean of the token vectors"
        path = output / f"{name}.mlpackage"
        mlmodel.save(str(path))
        size = sum(f.stat().st_size for f in path.rglob("*") if f.is_file())
        vectors, seconds = [], []
        for text in texts:
            encoded = tokenizer(text, truncation=True, max_length=LENGTHS[-1])
            length = next(n for n in LENGTHS if n >= len(encoded["input_ids"]))
            padded = tokenizer(text, truncation=True, max_length=length, padding="max_length", return_tensors="np")
            start = time.perf_counter()
            out = mlmodel.predict({"input_ids": padded["input_ids"].astype(np.int32), "attention_mask": padded["attention_mask"].astype(np.int32)})
            seconds.append(time.perf_counter() - start)
            vectors.append(out["embedding"][0])
        cosine = np.sum(np.array(vectors) * reference, axis=1)
        report[name] = {"megabytes": round(size / 1e6, 1), "lowestCosine": round(float(cosine.min()), 5), "meanCosine": round(float(cosine.mean()), 5),
                        "medianMilliseconds": round(1000 * float(np.median(seconds[1:])), 2)}
        print(name, report[name])

    manifest = {
        "model": model_dir.name, "dimensions": int(reference.shape[1]), "lengths": LENGTHS,
        "queryPrefix": common.QUERY_PREFIX, "passagePrefix": common.PASSAGE_PREFIX, **special, "variants": report,
    }
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2))
    print(f"-> {output}")


if __name__ == "__main__":
    main()
