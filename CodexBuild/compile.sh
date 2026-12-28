#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/modules"
/usr/bin/python3 CodexBuild/prepare.py
if [[ "${CODEX_CANVAS_TEST:-}" == "1" ]]; then
    options=(-Xswiftc -Onone)
else
    configuration=production
    if [[ "${CODEX_EXPLAINER_PREVIEW:-}" == "1" ]]; then configuration=preview; fi
    if [[ "${CODEX_DIRECTOR_PREVIEW:-}" == "1" ]]; then configuration=director; fi
    options=(--scratch-path "$PWD/.build/native/$configuration" -Xswiftc -Osize
             -Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xcc "-ffile-prefix-map=$PWD=.")
fi
swift build --package-path .build/native --disable-sandbox \
    --cache-path "$PWD/.build/cache" --config-path "$PWD/.build/config" \
    --security-path "$PWD/.build/security" -c release -j 5 \
    -Xswiftc -no-whole-module-optimization -Xswiftc -gnone "${options[@]}"
