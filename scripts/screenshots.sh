#!/usr/bin/env bash
#
# Nimmt die App-Store-Screenshots auf: englische Oberfläche, englische Beispielnotizen,
# iPhone 6,9″ und iPad 13″ (Statusleiste 9:41 mit vollem Akku) und Mac (2880 × 1800).
#
#   scripts/screenshots.sh                 alle Geräte
#   scripts/screenshots.sh iphone ipad     nur die genannten (iphone, ipad, mac)
#
# Ziel ist ~/Downloads/NotifyAI-Screenshots, ein anderer Ordner geht mit SCREENSHOTS_DIR=….
# Für den Mac braucht der Test-Runner die Bedienungshilfen-Berechtigung (siehe README, Bekannte Grenzen);
# Maus und Tastatur dabei nicht benutzen.
#
# Die Navigation steht in NotifyAIUITests/ScreenshotTests.swift, die Notizen in
# Packages/NotifyAIKit/Sources/NotifyAIServices/ScreenshotSampleData.swift (nur Debug-Builds).

set -euo pipefail

fail() { echo "✗ $*" >&2; exit 1; }
step() { echo "▸ $*"; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DEST="${SCREENSHOTS_DIR:-$HOME/Downloads/NotifyAI-Screenshots}"
OUT="build/screenshots"
TARGETS=("$@")
[[ ${#TARGETS[@]} -gt 0 ]] || TARGETS=(iphone ipad mac)
for target in "${TARGETS[@]}"; do
    [[ "$target" == iphone || "$target" == ipad || "$target" == mac ]] || fail "Unbekanntes Gerät: $target (iphone, ipad, mac)"
done

# Die UDID des ersten verfügbaren Simulators mit diesem Namen.
udid() {
    xcrun simctl list devices available -j | python3 -c '
import json, sys
name = sys.argv[1]
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if "iOS" in runtime:
        for device in devices:
            if device["name"] == name:
                print(device["udid"]); sys.exit(0)
sys.exit(1)' "$1"
}

# run_tests <Kürzel> <Destination> [Build-Einstellungen …]: startet die Tests und exportiert ihre Bilder nach
# $OUT/<Kürzel>-png, benannt nach dem Anhang (z. B. iPhone-2-Summary.png).
run_tests() {
    local target="$1" destination="$2"; shift 2
    local result="$OUT/$target.xcresult" log="$OUT/$target.log"
    rm -rf "${OUT:?}/${target:?}.xcresult" "${OUT:?}/${target:?}-attachments" "${OUT:?}/${target:?}-png"
    if ! TEST_RUNNER_NOTIFYAI_SCREENSHOTS=1 xcodebuild test \
        -project NotifyAI.xcodeproj -scheme NotifyAI \
        -destination "$destination" \
        -derivedDataPath "$OUT/DerivedData" -disableAutomaticPackageResolution \
        -only-testing:NotifyAIUITests/ScreenshotTests \
        -resultBundlePath "$result" "$@" \
        > "$log" 2>&1; then
        grep -E "error:|failed|✘" "$log" | head -20 >&2 || true
        fail "UI-Test für $target fehlgeschlagen. Log: $log"
    fi
    xcrun xcresulttool export attachments --path "$result" --output-path "$OUT/$target-attachments" >/dev/null
    mkdir -p "$OUT/$target-png"
    python3 - "$OUT/$target-attachments" "$OUT/$target-png" <<'EOF'
import json, shutil, sys
source, dest = sys.argv[1], sys.argv[2]
for test in json.load(open(f"{source}/manifest.json")):
    for attachment in test["attachments"]:
        name = attachment["suggestedHumanReadableName"].split("_")[0]
        # Nur die eigenen Bilder, keine automatischen Anhänge von XCTest.
        if name.split("-")[0] in ("iPhone", "iPad", "Mac"):
            shutil.copy(f"{source}/{attachment['exportedFileName']}", f"{dest}/{name}.png")
EOF
}

simulator() {
    local target="$1" name="$2" id
    id="$(udid "$name")" || fail "Simulator „$name“ fehlt. Xcode → Window → Devices and Simulators → + anlegen."
    step "$name: Simulator vorbereiten …"
    xcrun simctl boot "$id" 2>/dev/null || true
    xcrun simctl bootstatus "$id" -b >/dev/null
    xcrun simctl ui "$id" appearance light
    xcrun simctl status_bar "$id" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
        --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100

    step "$name: Screenshots aufnehmen …"
    run_tests "$target" "id=$id"
    xcrun simctl status_bar "$id" clear
}

mkdir -p "$OUT" "$DEST"

for target in "${TARGETS[@]}"; do
    # Gerätegrößen, die App Store Connect annimmt: 6,9″ (1320 × 2868) und 13″ (2064 × 2752).
    case "$target" in
        iphone) simulator iphone "iPhone 17 Pro Max" ;;
        ipad) simulator ipad "iPad Pro 13-inch (M5)" ;;
        mac)
            step "Mac: Screenshots aufnehmen …"
            # Ad-hoc signiert wie in scripts/ci.sh: Das Test-Target hat kein Team.
            run_tests mac "platform=macOS" CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
            for image in "$OUT"/mac-png/*.png; do
                swift scripts/frame-mac-screenshot.swift "$image" "$image.framed"
                mv "$image.framed" "$image"
            done
            ;;
    esac
    cp "$OUT/$target-png"/*.png "$DEST/"
    echo "  $(find "$OUT/$target-png" -name '*.png' | wc -l | tr -d ' ') Screenshots"
done

echo
echo "✓ Screenshots liegen in $DEST"
