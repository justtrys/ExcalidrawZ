#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
if command -v node >/dev/null 2>&1; then node --test CodexBuild/Tests/{WorksBridge,Explainer}.test.cjs; fi
swiftc -parse-as-library -DCODEX_DESKTOP -DCODEX_RUNTIME_TEST -module-cache-path .build/clang \
  ExcalidrawZ/SidebarTrailing/CodexChat/{CodexDiagram,CodexDirector,CodexExplainer,CodexMermaid,CodexRuntime,WorksRuntime,CodexStyle,CodexModels,CodexLayout,CodexTriptych,CodexGlyph,CodexRouter,CodexPalette,CodexExamples,CodexImage,CodexConnection,CodexHistoryStore,CodexHistoryTurn}.swift \
  CodexBuild/Tests/RuntimeTests.swift -o .build/runtime-tests
.build/runtime-tests
case "${1:-}" in
    --canvas|--director|--history|--folders|--bridge|--thumbnails) ;;
    *) exit 0 ;;
esac
if [[ ( "$1" == "--director" || "$1" == "--history" ) && -n "${2:-}" ]]; then
    echo "$1 only uses the local mock" >&2
    exit 1
fi
if [[ -e .build/QA ]]; then mv .build/QA "$(mktemp -d .build/previous-XXXXXX)/QA"; fi
mkdir -p .build/QA
cp ExcalidrawZ/Resources/template.excalidraw '.build/QA/Codex Flow.excalidraw'
# LaunchServices may deny directory listings and script access in Documents.
# Keep disposable inputs in TMPDIR and only write test results to the project.
fixtures="$(mktemp -d "${TMPDIR:-/tmp}/ExcalidrawZ-QA-XXXXXX")"
cleanupQAInputs() {
    local file
    for file in "$fixtures"/mock-codex "$fixtures"/expected-version "$fixtures"/second.excalidraw "$fixtures"/*.plan.json; do
        if [[ -f "$file" ]]; then unlink "$file"; fi
    done
    if [[ -d "$fixtures/ChatHistory" ]]; then mv "$fixtures/ChatHistory" .build/QA/; fi
    rmdir "$fixtures"
}
trap cleanupQAInputs EXIT
if [[ -n "${CODEX_EXPLAINER_FIXTURES:-}" ]]; then
    have_plans=false
    for file in "$CODEX_EXPLAINER_FIXTURES"/*.plan.json; do
        if [[ -f "$file" ]]; then cp "$file" "$fixtures/"; have_plans=true; fi
    done
    if [[ "$have_plans" != true ]]; then
        echo "No *.plan.json fixtures found in $CODEX_EXPLAINER_FIXTURES" >&2
        exit 1
    fi
fi
passes=(generate reopen)
if [[ "$1" == "--director" ]]; then touch .build/QA/director-only; passes=(director resume); fi
if [[ "$1" == "--history" ]]; then
    touch .build/QA/history-only
    cp ExcalidrawZ/Resources/template.excalidraw "$fixtures/second.excalidraw"
    passes=(save restore verify temporary)
fi
if [[ "$1" == "--bridge" ]]; then touch .build/QA/bridge-test; passes=(bridge); fi
if [[ "$1" == "--folders" ]]; then touch .build/QA/folder-test; passes=(folders); fi
if [[ "$1" == "--thumbnails" ]]; then touch .build/QA/thumbnails; passes=(thumbnails); fi
mock=""
case "${2:-}" in
    --live) touch .build/QA/live-cli ;;
    --works) touch .build/QA/live-works ;;
    *)
        mock="$fixtures/mock-codex"
        cp CodexBuild/Tests/mock-codex "$mock" ;;
esac
export CODEX_CANVAS_TEST=1
bash CodexBuild/compile.sh
/usr/bin/python3 CodexBuild/bundle.py
if [[ -n "$mock" ]]; then
    plutil -extract CFBundleShortVersionString raw ".build/test-dist/ExcalidrawZ Codex QA.app/Contents/Info.plist" > "$fixtures/expected-version"
fi
for pass in "${passes[@]}"; do
    if [[ "$pass" == reopen ]]; then touch .build/QA/reopen .build/QA/occlude; fi
    if [[ "$pass" == resume ]]; then touch .build/QA/resume; fi
    open --stdout "$PWD/.build/QA/$pass.stdout" --stderr "$PWD/.build/QA/$pass.stderr" \
        -g -W -n -a "$PWD/.build/test-dist/ExcalidrawZ Codex QA.app" "$PWD/.build/QA/Codex Flow.excalidraw" \
        --args -AppleLanguages '(zh-Hans)' -EZTestMock "$mock" -EZTestFixtures "$fixtures" -EZTestPass "$pass"
    cat .build/QA/report.txt
    grep -q '^PASS done' .build/QA/report.txt
    mv .build/QA/report.txt ".build/QA/$pass.txt"
done
