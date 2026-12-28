"""Assemble a separate, ad-hoc signed app. Never change the installed bundle."""
from pathlib import Path
import os, plistlib, shutil, subprocess

source = Path(os.getenv('EXCALIDRAWZ_251','/Applications/ExcalidrawZ.app')) / 'Contents'
installed = plistlib.loads((source/'Info.plist').read_bytes())
if (installed['CFBundleIdentifier'],installed['CFBundleShortVersionString']) != ('com.chocoford.excalidraw','2.5.1'):
    raise SystemExit('Set EXCALIDRAWZ_251 to an unmodified ExcalidrawZ 2.5.1.app')
subprocess.run(['codesign','--verify','--deep','--strict',source.parent],check=True)
testing = os.getenv('CODEX_CANVAS_TEST') == '1'
director = os.getenv('CODEX_DIRECTOR_PREVIEW') == '1'
explainer = os.getenv('CODEX_EXPLAINER_PREVIEW') == '1'
if sum([testing, director, explainer]) > 1: raise SystemExit('Choose one build configuration')
preview = director or explainer
configuration = '.build' if testing else 'director' if director else 'preview' if preview else 'production'
build = Path('.build/native') / configuration / 'release'
inputs = (build/'ExcalidrawZ.build/sources').read_text()
test_sources = ('CanvasSmoke.swift', 'DirectorSmoke.swift', 'HistorySmoke.swift', 'LinkedFolderSmoke.swift')
sidebar_sources = ('CodexChatView.swift', 'CodexDirector.swift', 'CodexDirectorViews.swift', 'CodexExplainer.swift',
                   'CodexHistoryStore.swift', 'CodexHistoryTurn.swift', 'CodexHistoryView.swift')
if any((name in inputs) != testing for name in test_sources) or not all(name in inputs for name in sidebar_sources):
    raise SystemExit('Unexpected sources for this configuration. Run compile.sh first.')
stage = Path('.build/test-dist' if testing else '.build/director-dist' if director else '.build/preview-dist' if preview else '.build/dist')
stage.mkdir(parents=True,exist_ok=True)
name = 'ExcalidrawZ Codex QA' if testing else 'ExcalidrawZ Codex'
if preview: name = 'ExcalidrawZ Director Preview' if director else 'ExcalidrawZ Explainer Preview'
dest = stage / (name+'.app')
if dest.exists():
    previous=plistlib.loads((dest/'Contents/Info.plist').read_bytes())
    if previous.get('CFBundleName') != name or dest.is_symlink():
        raise SystemExit('Unexpected bundle in staging directory')
    shutil.rmtree(dest)
app=dest/'Contents'
res=app/'Resources'
res.mkdir(parents=True)
shutil.copy2('CodexBuild/WorksBridge.cjs',res/'WorksBridge.cjs')
shutil.copy2('CodexBuild/DirectorExample.png',res/'DirectorExample.png')
shutil.copy2('CodexBuild/GettingStarted.txt',res/'GettingStarted.txt')
# Ship the reviewed contract, renderer and local examples only. Never execute
# a copy selected by the user, a model or an external skill installation.
skill = Path('CodexBuild/Skills/excalidraw-explainer')
for relative in ['references/contract.md', 'scripts/board.js',
                 *['assets/'+k+'.json' for k in ['flow','swimlane','experiment','architecture','timeline']]]:
    target = res / 'Explainer' / relative
    target.parent.mkdir(parents=True,exist_ok=True)
    shutil.copy2(skill/relative,target)
for palette in ('studio', 'lagoon', 'clay', 'monochrome'):
    sheet = Path('CodexBuild/Thumbnails') / ('recipes-' + palette + '.jpg')
    if sheet.exists(): shutil.copy2(sheet, res/sheet.name)
    elif not testing: raise SystemExit('Missing gallery sheet: ' + sheet.name)
(app/'MacOS').mkdir()
(app/'Frameworks').mkdir()
exe=app/'MacOS/ExcalidrawZ'
shutil.copy2(build/'ExcalidrawZ',exe)
subprocess.run(['install_name_tool','-add_rpath','@executable_path/../Frameworks',exe],check=True)
if not testing:
    # Remove debug records and local symbols, including linker object paths.
    subprocess.run(['/usr/bin/strip','-S','-x',exe],check=True)
    binary = exe.read_bytes()
    if any(name.encode().split(b'.')[0] in binary for name in test_sources) or os.fsencode(Path.cwd()) in binary:
        raise SystemExit('Unexpected test code or local build paths in production executable')
    for marker in ('CodexChatView', 'AI 绘图导演 v1', '继续这张导演图', 'CodexHistoryStore', 'CodexHistoryView'):
        if marker.encode() not in binary:
            raise SystemExit(f'Missing desktop feature: {marker}. Rebuild the app.')
    if not preview and b'127.0.0.1:18487/' not in binary:
        raise SystemExit('Expected the production editor endpoint.')
msal=app/'Frameworks/MSAL.framework'
shutil.copytree(build/'MSAL.framework',msal,symlinks=True)
for part in ['Headers','Modules']:
    link=msal/part
    if link.is_symlink(): link.unlink()
    folder=msal/'Versions/A'/part
    if folder.is_dir(): shutil.rmtree(folder)

# The upstream repository omits its compiled web editor and asset catalogs.
# Reuse the matching installed version for this Mac, never copy its executable,
# provisioning profile, account configuration, or service credentials.
patterns = ['Assets.car','*.icns','*.lproj','*.bundle','Model.momd','excalidraw-latest',
            'MathRendering','ExcalidrawDocument*.png','*.js','template.excalidraw',
            'CHANGELOG.md','*ToolSchema.json','AdjustElementsToolDescription.md','ExcalidrawMCPOptimized*']
for pattern in patterns:
    for item in (source/'Resources').glob(pattern):
        if item.is_dir():
            shutil.copytree(item,res/item.name,symlinks=True,ignore=shutil.ignore_patterns('*.js.map'))
        else: shutil.copy2(item,res/item.name)

# In the 2.5.1 web editor, applyExcalidrawZFileScene waits for a rendered frame
# AFTER applying the scene and awaiting the image cache. WebKit suspends rAF
# while the window is hidden. Its 30s timeout then rejects an already loaded
# file, leaving currentFileId stale. Limit the fallback to that single barrier
# in the copied editor. Do not alter global frame scheduling or other loads.
barrier = ('await this.latestImageCacheUpdate,await new Promise(s=>{requestAnimationFrame(()=>s())}),'
           'setTimeout(()=>{this.resetHistory()},200)')
guarded = '''await this.latestImageCacheUpdate,await new Promise(done=>{
    const frame = requestAnimationFrame(() => { clearInterval(watch); done() });
    const watch = setInterval(() => {
        if (document.hidden) {
            clearInterval(watch);
            cancelAnimationFrame(frame);
            done();
        }
    }, 400);
}),setTimeout(()=>{this.resetHistory()},200)'''
assets = res/'excalidraw-latest'/'assets'
matches = [p for p in assets.glob('index-*.js') if barrier in p.read_text()]
if len(matches) != 1 or matches[0].read_text().count(barrier) != 1:
    raise SystemExit('Unexpected editor version. Check the 2.5.1 scene-loading barrier.')
asset = matches[0]
# Forward only changed selection IDs when the main editor opts in. Preserve
# the original full-element dispatch in other clients (screen annotation).
selection = 'h?m.sendMessage({event:"didSelectElements",data:n}):m.sendMessage({event:"didUnselectAllElements"})'
editor = asset.read_text().replace(barrier,guarded)
if editor.count(selection) != 1:
    raise SystemExit('Unexpected editor version. Check the selection overlay bridge.')
asset.write_text(editor.replace(selection,
    'this.ownerWindow.__ezNotifySelectedIDs?this.ownerWindow.__ezNotifySelectedIDs(m,n):(' + selection + ')'))
shutil.copy2('ExcalidrawZ/Resources/overwrite_console.js', res/'overwrite_console.js')

shutil.copy2('LICENSE',res/'ExcalidrawZ-LICENSE.txt')
notices = res/'Licenses'
notices.mkdir()
for package in Path('.build/native/packages').iterdir():
    if not package.is_dir() or package.name in ('sparkle','xcstrings-tool-plugin'): continue
    for file in package.iterdir():
        if file.is_file() and file.stem.lower() in ('license','copying','notice'):
            shutil.copy2(file,notices/(package.name+'-'+file.name+'.txt'))
(res/'Secrets.plist').write_bytes(plistlib.dumps({'COLLAB_URL':'https://example.invalid'}))
info=plistlib.loads(Path('ExcalidrawZ/Info.plist').read_bytes())
for key in list(info):
    if key.startswith('SU') or key in ('CFBundleURLTypes','ExcalidrawZAppGroupIdentifier','UIBackgroundModes','NSUserActivityTypes'):
        del info[key]
for item in info['CFBundleDocumentTypes']: item['LSHandlerRank']='Alternate'
info.update(CFBundleExecutable='ExcalidrawZ',CFBundleIdentifier='io.github.justtrys.ExcalidrawZCodex',
            CFBundleShortVersionString='2.7.6',CFBundleVersion='127.0',CFBundleName=name,
            CFBundleDisplayName=name,CFBundleDevelopmentRegion='en',CFBundlePackageType='APPL',
            CFBundleIconFile=installed['CFBundleIconFile'],NSHighResolutionCapable=True,LSMinimumSystemVersion='15.0',
            NSPrincipalClass='NSApplication',NSHumanReadableCopyright='ExcalidrawZ © Chocoford · Codex community build')
if testing: info['CFBundleIdentifier'] += '.qa'
if preview:
    info['CFBundleIdentifier'] += '.directorpreview' if director else '.explainerpreview'
    for item in info.get('CFBundleDocumentTypes',[]): item['LSHandlerRank'] = 'None'
(app/'Info.plist').write_bytes(plistlib.dumps(info))
for target in [msal,dest]:
    subprocess.run(['codesign','--force','--sign','-','--timestamp=none',target],check=True)
subprocess.run(['codesign','--verify','--strict','--deep','--verbose=2',dest],check=True)
print(dest.resolve())
