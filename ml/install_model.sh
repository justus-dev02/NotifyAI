#!/usr/bin/env bash
#
# Compiles one variant of a converted model into the folder the app loads
# (CoreMLSentenceEmbedder): manifest.json, vocabulary.bin, model.mlmodelc, variant.txt.
#
#   ml/install_model.sh artifacts/e5-small-latin-notifyai-coreml int8            # -> ml/artifacts/search-models/<model>-int8
#   ml/install_model.sh artifacts/e5-small-latin-notifyai-coreml int8 --bundle   # also into the package: the model the app ships
#   ml/install_model.sh artifacts/e5-small-latin-notifyai-coreml int8 --app      # also into the app's container (Models/Search)
#
# The app ships a model (Sources/NotifyAISupport/SearchModel). One in Models/Search is used
# instead: --app tries another model on this Mac. Models need weights of their own in
# RelevanceModels.json (scripts/train-relevance.sh); without them only words are searched.

set -euo pipefail

ML="$(cd "$(dirname "$0")" && pwd -P)"
SOURCE="$ML/${1:?folder written by convert_coreml.py}"
VARIANT="${2:?float16, int8 or palettized4}"
MODEL="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['model'])" "$SOURCE/manifest.json")"
TARGET="$ML/artifacts/search-models/$MODEL-$VARIANT"

rm -rf "$TARGET"
mkdir -p "$TARGET"
cp "$SOURCE/manifest.json" "$SOURCE/vocabulary.bin" "$TARGET/"
echo "$VARIANT" > "$TARGET/variant.txt"
xcrun coremlcompiler compile "$SOURCE/$VARIANT.mlpackage" "$TARGET" > /dev/null
mv "$TARGET/$VARIANT.mlmodelc" "$TARGET/model.mlmodelc"
echo "-> $TARGET ($(du -sh "$TARGET" | cut -f1))"

if [[ "${3:-}" == "--bundle" ]]; then
    BUNDLED="$(dirname "$ML")/Packages/NotifyAIKit/Sources/NotifyAISupport/SearchModel"
    rm -rf "$BUNDLED"
    cp -R "$TARGET" "$BUNDLED"
    echo "-> $BUNDLED"
fi

if [[ "${3:-}" == "--app" ]]; then
    APP="$HOME/Library/Containers/com.justus.NotifyAI/Data/Library/Application Support/NotifyAI/Models/Search"
    rm -rf "$APP"
    mkdir -p "$(dirname "$APP")"
    cp -R "$TARGET" "$APP"
    echo "-> $APP"
fi
