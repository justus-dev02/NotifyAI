#!/bin/bash
# Trains the relevance models (RelevanceModels.json) on this Mac and reports how they do.
#
#   scripts/train-relevance.sh [--install]
#
# What it does (details: NotifyAITests/RelevanceTrainingTests.swift):
#   1. Checks that the training data is the one in ml/data-manifest.json.
#   2. Runs the training test at low priority: fit on the synthetic training projects, choose
#      regularization and threshold on the validation projects, measure on the hand-labeled
#      SearchEvaluationCorpus.json, which nothing is learned from.
#   3. Writes the result to build/ml/relevance/ (RelevanceModels.json, RelevanceTraining.md) and
#      records the run in ml/runs/.
#
# Without --install nothing in the app changes: read the report, compare with the shipped
# models, and only then install (copies both files into the package and docs/).
#
# The training data comes from `swift run -c release synthetic-corpus` in ml/datagen (Apple's
# on-device language model); see ml/README.md.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=build/ml/relevance
RESULT="$OUT/Training.xcresult"
MODELS=Packages/NotifyAIKit/Sources/NotifyAIKnowledge/Resources/RelevanceModels.json

[[ -f NotifyAITests/SyntheticTrainingCorpus.json ]] || {
    echo "NotifyAITests/SyntheticTrainingCorpus.json is missing: run ml/datagen first (ml/README.md)." >&2
    exit 1
}
python3 ml/tracking.py verify || {
    echo "The data differs from ml/data-manifest.json. If that is on purpose: python3 ml/tracking.py manifest" >&2
    exit 1
}

mkdir -p "$OUT"
rm -rf "$RESULT" "$OUT/attachments"
TEST_RUNNER_NOTIFYAI_TRAIN_RELEVANCE=1 ml/run-light.sh -- xcodebuild test \
    -project NotifyAI.xcodeproj -scheme NotifyAI -testPlan NotifyAI -destination 'platform=macOS' \
    -derivedDataPath build/ml/DerivedData -disableAutomaticPackageResolution \
    -only-testing:NotifyAITests/RelevanceTrainingTests \
    -resultBundlePath "$RESULT" CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= > "$OUT/xcodebuild.log" 2>&1 \
    || { tail -30 "$OUT/xcodebuild.log"; exit 1; }

xcrun xcresulttool export attachments --path "$RESULT" --output-path "$OUT/attachments" > /dev/null
python3 - "$OUT" <<'PY'
import json, shutil, sys
from pathlib import Path
out = Path(sys.argv[1])
manifest = json.loads((out / "attachments" / "manifest.json").read_text())
found = {}
for test in manifest:
    for item in test.get("attachments", []):
        found[item["suggestedHumanReadableName"].split("_")[0]] = out / "attachments" / item["exportedFileName"]
for name in ("RelevanceModels.json", "RelevanceTraining.md"):
    source = found.get(name.split(".")[0])
    if source is None:
        sys.exit(f"the test did not attach {name}")
    shutil.copy(source, out / name)
PY
python3 - <<'PY'
import sys
sys.path.insert(0, "ml")
import tracking
from pathlib import Path
with tracking.run("train-relevance", data=[tracking.ROOT / p for p in tracking.TRACKED_DATA]) as run:
    run.note("Report: build/ml/relevance/RelevanceTraining.md")
PY

echo
sed -n 1,60p "$OUT/RelevanceTraining.md"
echo
echo "Models: $OUT/RelevanceModels.json (shipped: $MODELS)"

if [[ ${1:-} == --install ]]; then
    cp "$OUT/RelevanceModels.json" "$MODELS"
    cp "$OUT/RelevanceTraining.md" docs/RelevanceTraining.md
    python3 ml/tracking.py manifest
    echo "Installed. Run the quality tests (scripts/ci.sh macos) before committing."
fi
