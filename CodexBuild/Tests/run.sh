#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
if command -v node >/dev/null 2>&1; then node --test CodexBuild/Tests/WorksBridge.test.cjs; fi
swiftc -parse-as-library -DCODEX_DESKTOP -module-cache-path .build/clang \
  ExcalidrawZ/SidebarTrailing/CodexChat/{CodexDiagram,CodexRuntime,WorksRuntime,CodexStyle,CodexModels,CodexLayout,CodexTriptych,CodexGlyph,CodexRouter,CodexPalette,CodexExamples,CodexImage,CodexConnection}.swift \
  CodexBuild/Tests/RuntimeTests.swift -o .build/runtime-tests
.build/runtime-tests
if [[ "${1:-}" != "--canvas" ]]; then exit 0; fi
if [[ -e .build/QA ]]; then mv .build/QA "$(mktemp -d .build/previous-XXXXXX)/QA"; fi
mkdir -p .build/QA
cp ExcalidrawZ/Resources/template.excalidraw '.build/QA/Codex Flow.excalidraw'
case "${2:-}" in
    --live) touch .build/QA/live-cli ;;
    --works) touch .build/QA/live-works ;;
    *) cp CodexBuild/Tests/mock-codex .build/QA/ ;;
esac
export CODEX_CANVAS_TEST=1
bash CodexBuild/compile.sh
/usr/bin/python3 CodexBuild/bundle.py
for pass in generate reopen; do
    if [[ "$pass" == reopen ]]; then touch .build/QA/reopen .build/QA/occlude; fi
    open --stdout "$PWD/.build/QA/$pass.stdout" --stderr "$PWD/.build/QA/$pass.stderr" \
        -g -W -n -a "$PWD/.build/test-dist/ExcalidrawZ Codex QA.app" "$PWD/.build/QA/Codex Flow.excalidraw" --args -AppleLanguages '(zh-Hans)'
    cat .build/QA/report.txt
    grep -q '^PASS done' .build/QA/report.txt
    mv .build/QA/report.txt ".build/QA/$pass.txt"
done
