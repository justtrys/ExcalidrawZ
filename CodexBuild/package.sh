#!/bin/bash
# Package only the production build and verify the contents of the mounted image.
set -euo pipefail
cd "$(dirname "$0")/.."
# Reuse SwiftPM's incremental cache but never package a stale binary after a
# QA or preview build. Nothing outside the production configuration is staged.
unset CODEX_CANVAS_TEST CODEX_DIRECTOR_PREVIEW CODEX_EXPLAINER_PREVIEW
bash CodexBuild/compile.sh
/usr/bin/python3 CodexBuild/bundle.py
app="ExcalidrawZ Codex.app"
arch="$(lipo -archs ".build/dist/$app/Contents/MacOS/ExcalidrawZ")"
version="$(plutil -extract CFBundleShortVersionString raw ".build/dist/$app/Contents/Info.plist")"
image="ExcalidrawZ-Codex-$version-$arch.dmg"
work="$(mktemp -d "$PWD/.build/dmg-XXXXXX")"
mkdir "$work/stage" "$work/mount"
mounted=no
cleanup() {
    if [[ "$mounted" == yes ]]; then hdiutil detach "$work/mount" || return; fi
    /usr/bin/python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1])' "$work"
}
trap cleanup EXIT
ditto ".build/dist/$app" "$work/stage/$app"
ln -s /Applications "$work/stage/Applications"
cp CodexBuild/GettingStarted.txt "$work/stage/使用说明.txt"
cp CodexBuild/DirectorExample.excalidraw "$work/stage/绘图导演示例.excalidraw"
ditto CodexBuild/Examples "$work/stage/风格样例"
hdiutil create -volname "ExcalidrawZ Codex" -srcfolder "$work/stage" \
    -format UDZO -fs HFS+ "$work/$image"
hdiutil verify "$work/$image"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$work/mount" "$work/$image"
mounted=yes
contents="$work/mount/$app/Contents"
test "$(readlink "$work/mount/Applications")" = /Applications
test "$(plutil -extract CFBundleIdentifier raw "$contents/Info.plist")" = io.github.justtrys.ExcalidrawZCodex
test -f "$contents/Resources/excalidraw-latest/index.html"
cmp "$contents/Resources/WorksBridge.cjs" CodexBuild/WorksBridge.cjs
cmp "$contents/Resources/DirectorExample.png" CodexBuild/DirectorExample.png
cmp "$work/mount/绘图导演示例.excalidraw" CodexBuild/DirectorExample.excalidraw
for resource in references/contract.md scripts/board.js assets/{flow,swimlane,experiment,architecture,timeline}.json; do
    cmp "CodexBuild/Skills/excalidraw-explainer/$resource" "$contents/Resources/Explainer/$resource"
done
for sheet in CodexBuild/Thumbnails/recipes-*.jpg; do
    cmp "$sheet" "$contents/Resources/$(basename "$sheet")"
done
cmp CodexBuild/GettingStarted.txt "$work/mount/使用说明.txt"
cmp "$contents/Resources/GettingStarted.txt" "$work/mount/使用说明.txt"
head -n 1 "$work/mount/使用说明.txt" | grep -Fq "ExcalidrawZ Codex $version "
test "$(plutil -extract CFBundleShortVersionString raw "$contents/Info.plist")" = "$version"
diff -r CodexBuild/Examples "$work/mount/风格样例"
codesign --verify --deep --strict --verbose=2 "$work/mount/$app"
cmp "$contents/MacOS/ExcalidrawZ" ".build/dist/$app/Contents/MacOS/ExcalidrawZ"
hdiutil detach "$work/mount"
mounted=no
mv "$work/$image" ".build/$image"
(cd .build && shasum -a 256 "$image" | tee "$image.sha256" && shasum -a 256 -c "$image.sha256")
