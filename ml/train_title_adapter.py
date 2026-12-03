"""Trains the outline title adapter: LoRA on Qwen3 4B (4-bit), with mlx-lm on this Mac.

Reads ml/artifacts/title-dataset (build_title_dataset.py) and writes the adapter to
ml/artifacts/title-adapter. Only the answer is learned (`--mask-prompt`): the model is to
write the titles, not to reproduce the request. The adapter is evaluated and installed into
the app by evaluate_title_adapter.py.

The base model is the catalog's exact revision (`LocalLanguageModel.catalog`, "qwen3-4b"), so
the adapter fits the weights the app downloads. Apple's own on-device model cannot take an
adapter: Apple removed custom adapters with iOS / macOS 27 (ml/README.md).

    ml/run-light.sh -- ml/.venv/bin/python ml/train_title_adapter.py
"""

import argparse
import json
import subprocess
import sys
import time
from pathlib import Path

import common  # noqa: F401  (sets HF_HOME inside the repository)
import outline_titles
import tracking

ML = Path(__file__).resolve().parent
DATA = ML / "artifacts" / "title-dataset"
ADAPTER = ML / "artifacts" / "title-adapter"

# Must match LocalLanguageModel.catalog ("qwen3-4b") and LanguageModelAdapter.outlineTitles.
BASE = "mlx-community/Qwen3-4B-4bit"
BASE_REVISION = "4dcb3d101c2a062e5c1d4bb173588c54ea6c4d25"

# Attention projections of the last 16 of 36 layers, rank 8: about 2.6 million weights,
# 10 MB in the app. The task is a format and a style, not new knowledge.
LORA = {
    "rank": 8,
    "scale": 20.0,
    "dropout": 0.05,
    "keys": ["self_attn.q_proj", "self_attn.k_proj", "self_attn.v_proj", "self_attn.o_proj"],
}


def base_model_path() -> str:
    from huggingface_hub import snapshot_download

    return snapshot_download(BASE, revision=BASE_REVISION,
                             allow_patterns=["*.safetensors", "*.json", "*.jinja", "*.txt"])


def count_rows(path: Path) -> int:
    return sum(1 for line in path.open() if line.strip())


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    # One pass: with about 230 examples the validation loss is lowest after the first epoch
    # (0.558) and rises after it (0.650 after three, train loss 0.06): the adapter learns the
    # examples by heart instead of the task (ml/runs, 2026-12-03).
    parser.add_argument("--epochs", type=float, default=1.0)
    parser.add_argument("--batch-size", type=int, default=4)
    parser.add_argument("--learning-rate", type=float, default=1e-4)
    parser.add_argument("--num-layers", type=int, default=16)
    parser.add_argument("--seed", type=int, default=7)
    args = parser.parse_args()

    train, valid = DATA / "train.jsonl", DATA / "valid.jsonl"
    if not train.exists() or not valid.exists():
        sys.exit("No training data: run ml/build_title_dataset.py first.")
    examples = count_rows(train)
    iters = max(1, round(args.epochs * examples / args.batch_size))

    config = {
        "model": base_model_path(),
        "train": True,
        "data": str(DATA),
        "fine_tune_type": "lora",
        "mask_prompt": True,
        "num_layers": args.num_layers,
        "batch_size": args.batch_size,
        "iters": iters,
        "learning_rate": args.learning_rate,
        "steps_per_report": 10,
        "steps_per_eval": max(10, iters // 6),
        "val_batches": -1,
        "save_every": iters,
        "adapter_path": str(ADAPTER),
        # Prompt and answer of the longest example stay far below this.
        "max_seq_length": 1536,
        "grad_checkpoint": True,
        "seed": args.seed,
        "lora_parameters": LORA,
    }
    ADAPTER.mkdir(parents=True, exist_ok=True)
    config_path = ADAPTER / "training-config.yaml"
    # mlx-lm reads YAML; JSON is valid YAML.
    config_path.write_text(json.dumps(config, indent=2))

    params = {"base": BASE, "base_revision": BASE_REVISION, "iters": iters, "examples": examples,
              "lora": LORA, **vars(args)}
    data = [train, valid, outline_titles.SPEC_PATH]
    with tracking.run("train-title-adapter", params=params, data=data) as run:
        started = time.time()
        command = [sys.executable, "-m", "mlx_lm", "lora", "-c", str(config_path)]
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        validation_losses = []
        train_loss = None
        for line in process.stdout:
            print(line, end="", flush=True)
            if "Val loss" in line:
                validation_losses.append(float(line.split("Val loss")[1].split(",")[0].strip()))
            if "Train loss" in line:
                train_loss = float(line.split("Train loss")[1].split(",")[0].strip())
        if process.wait() != 0:
            raise SystemExit(f"mlx_lm lora failed ({process.returncode})")
        run.metric("minutes", round((time.time() - started) / 60, 1))
        if validation_losses:
            run.metric("validation_loss_first", validation_losses[0])
            run.metric("validation_loss_last", validation_losses[-1])
        if train_loss is not None:
            run.metric("train_loss_last", train_loss)
        size = (ADAPTER / "adapters.safetensors").stat().st_size
        run.metric("adapter_megabytes", round(size / 1e6, 1))
        print(f"Adapter: {ADAPTER} ({size / 1e6:.1f} MB). Next: ml/evaluate_title_adapter.py")


if __name__ == "__main__":
    main()
