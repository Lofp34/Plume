#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if ! xcrun --sdk iphonesimulator --show-sdk-path >/dev/null 2>&1; then
    echo "Vérification indisponible. Xcode et le SDK du simulateur iOS sont nécessaires." >&2
    exit 2
fi
build=$(mktemp -d "${TMPDIR:-/tmp}/Plume-check.XXXXXXXX")
xcodebuild -project Plume.xcodeproj -scheme Plume -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath "$build" CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build
app="$build/Build/Products/Debug-iphonesimulator/Plume.app"
test -x "$app/Plume"
test -x "$app/PlugIns/PlumeClavier.appex/PlumeClavier"
for resource in Regles.js fr-de.tzf tinypar.tpar silero_vad.onnx; do test -s "$app/$resource"; done
echo "App et clavier compilés dans $app"
