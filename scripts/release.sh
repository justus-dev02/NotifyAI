#!/usr/bin/env bash
#
# Baut NotifyAI für den App Store und lädt die Builds zu App Store Connect hoch.
#
#   scripts/release.sh 1.0.0            iOS (iPhone, iPad) und macOS
#   scripts/release.sh 1.0.0 ios        nur iOS
#   scripts/release.sh 1.0.0 macos      nur macOS
#
# Danach erscheinen die Builds nach etwa 10–30 Minuten in App Store Connect unter TestFlight. Testen,
# Screenshots und Texte pflegen und zur Prüfung einreichen geschieht im Browser (docs/Publishing.md).
#
# Voraussetzungen: sauberer Git-Stand, App-Eintrag in App Store Connect mit der Bundle-ID com.justus.NotifyAI
# und beiden Plattformen, angemeldeter Apple-Account in Xcode (Einstellungen → Accounts) oder ein
# App-Store-Connect-API-Schlüssel in ASC_KEY_PATH, ASC_KEY_ID und ASC_ISSUER_ID.

set -euo pipefail

usage() {
    sed -n '3,14p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
}

fail() { echo "✗ $*" >&2; exit 1; }
step() { echo "▸ $*"; }

[[ $# -ge 1 ]] || usage
VERSION="$1"; shift
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Version muss die Form 1.2.3 haben, nicht „$VERSION“."
PLATFORMS=("$@")
[[ ${#PLATFORMS[@]} -gt 0 ]] || PLATFORMS=(ios macos)
for platform in "${PLATFORMS[@]}"; do
    [[ "$platform" == ios || "$platform" == macos ]] || usage
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

OUT="build/release"
# App Store Connect verlangt pro Version steigende Nummern. Die Anzahl der Commits steigt mit jedem Release.
BUILD_NUMBER="$(git rev-list --count HEAD)"

XCODE_AUTH=()
if [[ -n "${ASC_KEY_PATH:-}" ]]; then
    XCODE_AUTH=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "${ASC_KEY_ID:?ASC_KEY_ID fehlt}" -authenticationKeyIssuerID "${ASC_ISSUER_ID:?ASC_ISSUER_ID fehlt}")
fi

[[ -z "$(git status --porcelain)" ]] || fail "Es gibt nicht committete Änderungen. Bitte erst committen – der Build soll genau einem Commit entsprechen."
# MLX übersetzt Metal-Shader. Früh prüfen, nicht erst nach Minuten im Build.
xcrun metal --version >/dev/null 2>&1 || fail "Die Metal-Toolchain fehlt: xcodebuild -downloadComponent MetalToolchain"

rm -rf "$OUT"
mkdir -p "$OUT"

# Erst alles bauen, dann hochladen: Scheitert eine Plattform, ist noch nichts bei Apple.
for platform in "${PLATFORMS[@]}"; do
    [[ "$platform" == ios ]] && destination="generic/platform=iOS" || destination="generic/platform=macOS"
    step "Baue NotifyAI $VERSION (Build $BUILD_NUMBER) für $platform …"
    xcodebuild archive \
        -project NotifyAI.xcodeproj -scheme NotifyAI \
        -configuration Release -destination "$destination" \
        -derivedDataPath "$OUT/DerivedData" -archivePath "$OUT/$platform.xcarchive" \
        -disableAutomaticPackageResolution \
        MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
        -allowProvisioningUpdates ${XCODE_AUTH[@]+"${XCODE_AUTH[@]}"} \
        -quiet
done

for platform in "${PLATFORMS[@]}"; do
    step "Lade den Build für $platform zu App Store Connect hoch …"
    xcodebuild -exportArchive \
        -archivePath "$OUT/$platform.xcarchive" -exportPath "$OUT/export-$platform" \
        -exportOptionsPlist scripts/ExportOptions-AppStore.plist \
        -allowProvisioningUpdates ${XCODE_AUTH[@]+"${XCODE_AUTH[@]}"} \
        || fail "Upload für $platform fehlgeschlagen. Häufigste Ursachen: Build-Nummer $BUILD_NUMBER schon hochgeladen (neuen Commit machen) oder App-Eintrag bzw. Plattform fehlt in App Store Connect."
done

echo
echo "✓ NotifyAI $VERSION (Build $BUILD_NUMBER) ist hochgeladen: ${PLATFORMS[*]}."
echo "  Nach der Verarbeitung bei Apple (meist 10–30 Minuten) erscheint der Build in App Store Connect unter TestFlight."
