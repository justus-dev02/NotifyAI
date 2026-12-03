"""Records every training and evaluation run, so a result can be reproduced and compared.

A run is one JSON file in `ml/runs/`, written when the run ends:

    with tracking.run("evaluate-diarization", params={"min_segment": 0.5}, data=[corpus]) as run:
        ...
        run.metric("der", 11.6)

It holds what a result depends on: the git commit and whether the working tree had changes,
the parameters, the SHA-256 of every data file, the versions of the tools, the machine, the
duration and the metrics. Runs are kept in git, so the history of every number is the history
of the repository. A run that fails is recorded too, with its error.

Data is versioned by `ml/data-manifest.json`: the hash and size of every corpus the scripts
read. `python ml/tracking.py manifest` writes it, `python ml/tracking.py verify` fails when a
file differs from it, so a changed corpus shows up as a changed manifest in the same commit.

    python ml/tracking.py manifest     # after changing a corpus on purpose
    python ml/tracking.py verify       # in CI and before training
    python ml/tracking.py list         # the recorded runs, newest last
"""

import hashlib
import json
import platform
import subprocess
import sys
import time
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path

ML = Path(__file__).resolve().parent
ROOT = ML.parent
RUNS = ML / "runs"
MANIFEST = ML / "data-manifest.json"

# What the scripts read. Paths relative to the repository root.
TRACKED_DATA = [
    "NotifyAITests/OutlineTitlePrompt.json",
    "NotifyAITests/SearchEvaluationCorpus.json",
    "NotifyAITests/SyntheticTrainingCorpus.json",
    "NotifyAITests/TokenizerParity.json",
    "Packages/NotifyAIKit/Sources/NotifyAIKnowledge/Resources/RelevanceModels.json",
]


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def git(*arguments: str) -> str:
    result = subprocess.run(["git", "-C", str(ROOT), *arguments], capture_output=True, text=True)
    return result.stdout.strip() if result.returncode == 0 else ""


def describe(path: Path) -> dict:
    return {"sha256": sha256(path), "bytes": path.stat().st_size}


def package_version(name: str) -> str | None:
    try:
        from importlib.metadata import version

        return version(name)
    except Exception:
        return None


class Run:
    """The record of one run; `metric` and `note` add to it."""

    def __init__(self, name: str, params: dict, data: list[Path]):
        self.record = {
            "name": name,
            "started": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "git": {
                "commit": git("rev-parse", "HEAD"),
                "dirty": bool(git("status", "--porcelain", "--untracked-files=no")),
            },
            "params": params,
            "data": {str(Path(p).resolve().relative_to(ROOT)) if Path(p).resolve().is_relative_to(ROOT) else str(p):
                     describe(Path(p)) for p in data if Path(p).exists()},
            "environment": {
                "python": platform.python_version(),
                "machine": platform.platform(),
                "torch": package_version("torch"),
                "coremltools": package_version("coremltools"),
                "sentence-transformers": package_version("sentence-transformers"),
            },
            "metrics": {},
            "notes": [],
        }
        self._start = time.monotonic()

    def metric(self, name: str, value: float) -> None:
        self.record["metrics"][name] = value

    def note(self, text: str) -> None:
        self.record["notes"].append(text)

    def finish(self, error: BaseException | None = None) -> Path:
        self.record["seconds"] = round(time.monotonic() - self._start, 1)
        if error is not None:
            self.record["error"] = f"{type(error).__name__}: {error}"
        RUNS.mkdir(exist_ok=True)
        stamp = self.record["started"].replace(":", "").replace("-", "")
        path = RUNS / f"{stamp}-{self.record['name']}.json"
        path.write_text(json.dumps(self.record, indent=2, sort_keys=True) + "\n")
        return path


@contextmanager
def run(name: str, params: dict | None = None, data: list[Path] | None = None):
    """Records the run when the block ends, also when it fails."""
    current = Run(name, params or {}, data or [])
    try:
        yield current
    except BaseException as error:
        current.finish(error)
        raise
    path = current.finish()
    print(f"run recorded: {path.relative_to(ROOT)}")


# MARK: - Data manifest


def write_manifest() -> None:
    entries = {}
    for relative in TRACKED_DATA:
        path = ROOT / relative
        if path.exists():
            entries[relative] = describe(path)
    MANIFEST.write_text(json.dumps(entries, indent=2, sort_keys=True) + "\n")
    print(f"{len(entries)} files -> {MANIFEST.relative_to(ROOT)}")


def verify_manifest() -> bool:
    if not MANIFEST.exists():
        print("no manifest; run: python ml/tracking.py manifest")
        return False
    expected = json.loads(MANIFEST.read_text())
    ok = True
    for relative, entry in expected.items():
        path = ROOT / relative
        if not path.exists():
            print(f"missing: {relative}")
            ok = False
        elif sha256(path) != entry["sha256"]:
            print(f"changed: {relative}")
            ok = False
    for relative in TRACKED_DATA:
        if relative not in expected and (ROOT / relative).exists():
            print(f"not in the manifest: {relative}")
            ok = False
    print("data matches the manifest" if ok else "data differs from the manifest")
    return ok


def list_runs() -> None:
    for path in sorted(RUNS.glob("*.json")):
        record = json.loads(path.read_text())
        metrics = ", ".join(f"{key} {value:.4g}" for key, value in record["metrics"].items())
        flag = " (uncommitted changes)" if record["git"]["dirty"] else ""
        print(f"{record['started']}  {record['name']:28} {record['git']['commit'][:8]}{flag}  {metrics}")


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "manifest":
        write_manifest()
    elif command == "verify":
        sys.exit(0 if verify_manifest() else 1)
    elif command == "list":
        list_runs()
    else:
        sys.exit(__doc__)
