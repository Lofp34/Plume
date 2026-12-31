#!/bin/bash
# Vecteurs de test synthétiques, sans compte, microphone ou réseau.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d "${TMPDIR:-/tmp}/Plume-tests.XXXXXXXX")
trap 'rm -rf -- "$out"' EXIT
flags=(-module-cache-path "$out/ModuleCache" -swift-version 5)
swiftc "${flags[@]}" App/Rules.swift Shared/Bridge.swift Checks/Run.swift -o "$out/run"
"$out/run"
swiftc "${flags[@]}" App/{Rules,LexiconSync}.swift Checks/Sync.swift -o "$out/sync"
node Checks/interop.mjs "$out/sync"
for test in DictationEdits DraftBuffer; do
    cat "Keyboard/$test.swift" "Checks/$test.swift" | swiftc "${flags[@]}" -parse-as-library - -o "$out/$test"
    "$out/$test"
done
