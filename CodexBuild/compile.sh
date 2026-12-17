#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/modules"
/usr/bin/python3 CodexBuild/prepare.py
if [[ "${CODEX_CANVAS_TEST:-}" == "1" ]]; then
    options=(-Xswiftc -Onone)
else
    options=(--scratch-path "$PWD/.build/native/production" -Xswiftc -Osize
             -Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xcc "-ffile-prefix-map=$PWD=.")
fi
swift build --package-path .build/native --disable-sandbox \
    --cache-path "$PWD/.build/cache" --config-path "$PWD/.build/config" \
    --security-path "$PWD/.build/security" -c release -j 5 \
    -Xswiftc -no-whole-module-optimization -Xswiftc -gnone "${options[@]}"
