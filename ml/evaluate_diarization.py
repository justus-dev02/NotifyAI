"""Measures the speaker diarization of the app on AMI and sweeps its parameters.

The app diarizes with FluidAudio's offline pipeline (`NeuralSpeakerDiarizer`: pyannote
segmentation, WeSpeaker embeddings, PLDA, VBx). FluidAudio ships a benchmark for exactly that
pipeline (`fluidaudiocli diarization-benchmark --mode offline`), which scores it against the
reference annotations of AMI (collar 0.25 s, overlap ignored). This script runs it for a set of
meetings and configurations and prints one table, so a change is only adopted when it beats the
baseline on every group of meetings, not on one.

Build the tool once, outside the repository:

    cp -R Packages/NotifyAIKit/.build/checkouts/FluidAudio /tmp/fa && cd /tmp/fa
    swift build -c release --product fluidaudiocli

Then, from a directory that may hold the dataset (it downloads AMI there, several GB):

    python ml/evaluate_diarization.py --cli /tmp/fa/.build/release/fluidaudiocli \\
        --sweep threshold=0.5,0.6,0.7,0.8

`--sweep name=a,b,c` varies one option of the CLI (`--name`) around the baseline, which is the
app's configuration (`OfflineDiarizerConfig.default`: every option at the CLI default). Repeat
`--sweep` for several options; each is varied on its own, not as a grid.

Results go to `--output` as JSON (default: diarization-results.json in the working directory).
"""

import argparse
import json
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import tracking

# One meeting per speaker group of AMI, as in FluidAudio's own subset: groups differ in room,
# microphone and speakers, so a setting that helps one group and hurts another shows.
MEETINGS = ["ES2004a", "IS1009a", "EN2002a", "TS3003a"]
BASELINE = "baseline"
ATTEMPTS = 3


def run(cli: Path, meeting: str, options: list[str]) -> dict:
    """DER and its parts for one meeting; raises when the tool fails or reports nothing."""
    with tempfile.TemporaryDirectory() as folder:
        output = Path(folder) / "result.json"
        command = [
            str(cli), "diarization-benchmark", "--mode", "offline", "--dataset", "ami-sdm",
            "--single-file", meeting, "--auto-download", "--output", str(output), *options,
        ]
        # Core ML can fail once while the Neural Engine is busy with other work; a second try
        # tells that apart from a meeting the tool cannot process.
        for attempt in range(ATTEMPTS):
            completed = subprocess.run(command, capture_output=True, text=True)
            if completed.returncode == 0 and output.exists():
                break
            print(f"{meeting} {options}: attempt {attempt + 1} failed", file=sys.stderr, flush=True)
            time.sleep(20)
        else:
            sys.exit(f"{meeting} {options}: the benchmark failed\n{completed.stderr[-800:]}")
        results = json.loads(output.read_text())
    if not results:
        sys.exit(f"{meeting} {options}: the benchmark returned no result")
    return results[0]


def configurations(sweeps: list[str]) -> dict[str, list[str]]:
    """The baseline and one configuration per swept value, by name."""
    configs: dict[str, list[str]] = {BASELINE: []}
    for sweep in sweeps:
        name, _, values = sweep.partition("=")
        if not name or not values:
            sys.exit(f"--sweep expects name=a,b,c, not '{sweep}'")
        for value in values.split(","):
            configs[f"{name}={value}"] = [f"--{name}", value]
    return configs


def summarize(rows: dict[str, dict]) -> dict:
    """Mean DER, its parts and the share of meetings with the right speaker count."""
    def mean(key: str) -> float:
        return statistics.fmean(row[key] for row in rows.values())

    return {
        "der": mean("der"),
        "miss": mean("missRate"),
        "falseAlarm": mean("falseAlarmRate"),
        "confusion": mean("speakerErrorRate"),
        "speakersCorrect": sum(
            row["detectedSpeakers"] == row["groundTruthSpeakers"] for row in rows.values()
        ) / len(rows),
        "worstDer": max(row["der"] for row in rows.values()),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cli", type=Path, required=True, help="path of the built fluidaudiocli")
    parser.add_argument("--meetings", nargs="+", default=MEETINGS)
    parser.add_argument("--sweep", action="append", default=[], metavar="NAME=A,B,C")
    parser.add_argument("--output", type=Path, default=Path("diarization-results.json"))
    arguments = parser.parse_args()
    if not arguments.cli.exists():
        sys.exit(f"{arguments.cli} does not exist; build it as described in the module's help")

    results: dict[str, dict] = {}
    params = {"meetings": arguments.meetings, "sweep": arguments.sweep, "cli": str(arguments.cli)}
    with tracking.run("evaluate-diarization", params=params) as record:
        for name, options in configurations(arguments.sweep).items():
            rows = {meeting: run(arguments.cli, meeting, options) for meeting in arguments.meetings}
            results[name] = {"meetings": rows, "summary": summarize(rows)}
            summary = results[name]["summary"]
            record.metric(f"der[{name}]", summary["der"])
            print(f"{name:28} DER {summary['der']:5.2f}  miss {summary['miss']:5.2f}  "
                  f"FA {summary['falseAlarm']:5.2f}  confusion {summary['confusion']:5.2f}  "
                  f"speaker count {summary['speakersCorrect']:4.0%}  worst {summary['worstDer']:5.2f}", flush=True)
        arguments.output.write_text(json.dumps(results, indent=2))

    baseline = results[BASELINE]["summary"]["der"]
    best = min(results, key=lambda name: results[name]["summary"]["der"])
    print(f"\nbaseline {baseline:.2f} %, best {best} with {results[best]['summary']['der']:.2f} %")


if __name__ == "__main__":
    main()
