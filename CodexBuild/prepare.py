"""Stage a SwiftPM build from the pinned sources using only Command Line Tools."""
from pathlib import Path
import os, subprocess, re, xml.etree.ElementTree as ET
base = Path('.build/native')
deps = base / 'packages'
src = base / 'Sources'
src.mkdir(parents=True, exist_ok=True)
testing = os.getenv('CODEX_CANVAS_TEST') == '1'
director = os.getenv('CODEX_DIRECTOR_PREVIEW') == '1'
explainer = os.getenv('CODEX_EXPLAINER_PREVIEW') == '1'
if sum([testing, director, explainer]) > 1: raise SystemExit('Choose one build configuration')
preview = director or explainer
app_folder = 'ExcalidrawZ Codex QA' if testing else 'ExcalidrawZ Codex'
if preview: app_folder = 'ExcalidrawZ Director Preview' if director else 'ExcalidrawZ Explainer Preview'
staged = set()
def write(path, text):
    if path.parent == src: staged.add(path)
    if not path.exists() or path.read_text() != text:
        path.parent.mkdir(exist_ok=True, parents=True)
        path.write_text(text)
def without_previews(s):
    # CLT does not ship Xcode's SwiftUI preview macro.
    pattern = r'(?m)^(\s*)#Preview[^\n]*\{'
    while m := re.search(pattern, s):
        depth = 1
        for brace in re.finditer(r'[{}]',s[m.end():]):
            depth += 1 if brace[0]=='{' else -1
            if depth==0:
                s=s[:m.start()]+'\n'+s[m.end()+brace.end():]
                break
        else: raise ValueError('Unclosed preview')
    return re.sub(r'(?m)^[ \t]*@available\([^\n]+\)\s*(?=#endif|\Z)', '\n', s)
for p in deps.glob('*/Package*.swift'):
    if p.parent.name == 'xcstrings-tool-plugin': continue
    s = p.read_text()
    # Test-only packages are not in the application's lock file.
    s = re.sub(r'\.package\(\s*url: "https://github.com/pointfreeco/swift-snapshot-testing",\s*from: "[^"]+"\s*\),?', '', s)
    s = re.sub(r'\.product\(name: "SnapshotTesting", package: "swift-snapshot-testing"\),?', '', s)
    def local(m):
        name=m[1].removesuffix('.git').lower()
        return '.package(path: "../'+name+'")'
    s = re.sub(r'\.package\(url: "https://github.com/[^/]+/([^"]+)", [^\n]*?\)\)?(?=,?\s*$)',local,s,flags=re.M)
    if p.parent.name == 'microsoft-authentication-library-for-objc':
        s = re.sub(r'\.binaryTarget\(\s*name: "(\w+)",\s*url: [^,]+,\s*checksum: [^\)]+\)',r'.binaryTarget(name: "\1", path: "\1.xcframework")',s)
    for product in ['AlertToast','SFSafeSymbols','ShapeBuilder','SwiftyAlert','SplitView','Kingfisher']:
        s=s.replace(f'.package(path: "../{product.lower()}")',f'.package(name: "{product}", path: "../{product.lower()}")')
    write(p,s)
for name in ['chocofordkit','keyboardshortcuts','openai','swiftui-introspect','vortex']:
    for p in (deps/name/'Sources').rglob('*.swift'):
        write(p,without_previews(p.read_text()))
products = {'chocofordkit':'ChocofordUI','llmkit':'LLMKit','llmcore':'LLMCore','swift-log':'Logging','keyboardshortcuts':'KeyboardShortcuts','flyingfox':'FlyingFox','fseventswrapper':'FSEventsWrapper','vortex':'Vortex','smoothgradient':'SmoothGradient','swiftyalert':'SwiftyAlert','swift-markdown-ui':'MarkdownUI','zlib':'Zlib','microsoft-authentication-library-for-objc':'MSAL'}
manifest = """// swift-tools-version: 5.10
import PackageDescription
let package = Package(name:"ExcalidrawZ", platforms:[.macOS("15.0")], dependencies:[
""" + ''.join(f' .package(path: "packages/{k}"),\n' for k in products) + """
], targets:[.executableTarget(name:"ExcalidrawZ",dependencies:[
""" + ''.join(f' .product(name:"{v}",package:"{k}"),\n' for k,v in products.items()) + """
],path:"Sources", swiftSettings:[.define("CODEX_DESKTOP"),.unsafeFlags(["-enable-batch-mode","-driver-batch-count","12","-incremental"])])])
"""
write(base/'Package.swift',manifest)

# Generate the declarations normally provided by Xcode Core Data codegen.
model = ET.parse('ExcalidrawZ/Model.xcdatamodeld/Model.xcdatamodel/contents')
swift = 'import Foundation\nimport CoreData\n'
types = {'Boolean':'Bool','Integer 32':'Int32','Integer 64':'Int64','Double':'Double',
         'Binary':'Data?', 'String':'String?', 'Date':'Date?', 'UUID':'UUID?', 'URI':'URL?'}
for entity in model.findall('entity'):
    name = entity.get('name')
    swift += f'''
@objc({name})
public class {name}: NSManagedObject, Identifiable {{
    @nonobjc public class func fetchRequest() -> NSFetchRequest<{name}> {{
        NSFetchRequest<{name}>(entityName: "{name}")
    }}
'''
    for attr in entity.findall('attribute'):
        swift += f"    @NSManaged public var {attr.get('name')}: {types[attr.get('attributeType')]}\n"
    for rel in entity.findall('relationship'):
        field, dest = rel.get('name'), rel.get('destinationEntity')
        many = rel.get('toMany') == 'YES'
        swift += f"    @NSManaged public var {field}: {'NSSet' if many else dest}?\n"
        if many:
            cap = field[0].upper() + field[1:]
            for op, prep in [('add','To'), ('remove','From')]:
                swift += f"    @objc({op}{cap}Object:) @NSManaged public func {op}{prep}{cap}(_ value: {dest})\n"
                swift += f"    @objc({op}{cap}:) @NSManaged public func {op}{prep}{cap}(_ values: NSSet)\n"
    swift+='}\n'
write(src/'Managed.swift',swift)
catalog=Path('ExcalidrawZ/Localizable.xcstrings')
strings=base/'Strings.swift'
if not strings.exists() or strings.stat().st_mtime < catalog.stat().st_mtime:
    generator=next((deps/'xcstrings-tool-plugin').glob('*.artifactbundle/*/bin/xcstrings-tool'))
    subprocess.run([generator,catalog,'--output',strings],check=True)
write(src/'Strings.swift',strings.read_text().replace('Bundle.module.bundleURL','Bundle.main.bundleURL'))
excluded = {'PersistenceController+PreviewExt.swift','MigrateToNewVersion.swift','ExcalidrawImageRenderer_File.swift','Store_NonAppStore.swift'}
for p in Path('ExcalidrawZ').rglob('*.swift'):
    if p.name in excluded or 'Sparkle' in p.parts: continue
    s=without_previews(p.read_text())
    if p.name in ['ExcalidrawZApp.swift','GeneralSettingsView.swift','SettingsView.swift']:
        s=s.replace('!APP_STORE','!APP_STORE && !CODEX_DESKTOP')
    # The local build has its own support directory, no upstream update feed
    # and no Apple team entitlement to open the upstream CloudKit container.
    if p.name == 'PersistenceController.swift':
        s=s.replace('!UserDefaults.standard.bool(forKey: "DisableCloudSync")','false')
        s=s.replace('container.persistentStoreDescriptions.first?.url ??','')
        s=s.replace('appendingPathComponent("ExcalidrawZ"','appendingPathComponent("ExcalidrawZ Codex"')
    if p.name == 'ExcalidrawZApp.swift':
        s=s.replace('// Configure logging level','UserDefaults.standard.set(true, forKey: "DisableCloudSync")')
    if '.applicationSupportDirectory' in s:
        for folder in ['backups','LocalFileCache','FileStorage','ViewportState','CloudStorage']:
            s=s.replace('appendingPathComponent("'+folder+'"','appendingPathComponent("ExcalidrawZ Codex/'+folder+'"')
            s=s.replace('appending(path: "'+folder+'"','appending(path: "ExcalidrawZ Codex/'+folder+'"')
    # Keep separate loopback endpoints when both apps are open.
    s=s.replace('127.0.0.1:8487/','127.0.0.1:18487/')
    s=s.replace('port: UInt16 = 8487','port: UInt16 = 18487')
    s=s.replace('defaultPort: UInt16 = 8490','defaultPort: UInt16 = 18490')
    if src/p.name in staged:
        raise ValueError('Duplicate file name in SwiftPM staging: '+p.name)
    if testing or preview:
        port = 48487 if director else 38487 if preview else 28487
        s=s.replace('127.0.0.1:18487/', f'127.0.0.1:{port}/')
        s=s.replace('port: UInt16 = 18487',f'port: UInt16 = {port}')
        s=s.replace('defaultPort: UInt16 = 18490',f'defaultPort: UInt16 = {port+3}')
        s=s.replace('appendingPathComponent("ExcalidrawZ Codex','appendingPathComponent("'+app_folder)
        s=s.replace('appending(path: "ExcalidrawZ Codex','appending(path: "'+app_folder)
    write(src/p.name,s)

# Load precompiled asset catalogs from the matching 2.5.1 resource bundles.
for directory, bundle in [('vortex/Sources/Vortex','Vortex_Vortex'), ('chocofordkit/Sources/UI','ChocofordKit_ChocofordUI'), ('keyboardshortcuts/Sources/KeyboardShortcuts','KeyboardShortcuts_KeyboardShortcuts')]:
    target=deps/directory
    for path in target.rglob('*.swift'):
        text=path.read_text().replace('Bundle.module','Bundle.desktopResources').replace('bundle: .module','bundle: .desktopResources')
        write(path,text)
    write(target/'DesktopResources.swift',f'''import Foundation
extension Bundle {{
    static let desktopResources = Bundle.main.url(forResource: "{bundle}", withExtension: "bundle")
        .flatMap(Bundle.init(url:)) ?? Bundle.main
}}
''')

policy=deps/'keyboardshortcuts/Sources/KeyboardShortcuts/ConflictPolicy.swift'
write(policy,policy.read_text().replace("""@Entry
	var keyboardShortcutsConflictPolicy = KeyboardShortcuts.ConflictPolicy.default""","""private struct ConflictKey: EnvironmentKey {
        static let defaultValue = KeyboardShortcuts.ConflictPolicy.default
    }
    var keyboardShortcutsConflictPolicy: KeyboardShortcuts.ConflictPolicy {
        get { self[ConflictKey.self] }
        set { self[ConflictKey.self] = newValue }
    }"""))

# Names otherwise emitted by Xcode's asset and string symbol generators.
write(src/'DesktopCatalog.swift','''import SwiftUI
extension ShapeStyle where Self == Color {
    static var accent: Color { Color("AccentColor") }
}
extension View {
    func help(_ key: String.Localizable) -> some View {
        help(String(localizable: key))
    }
}
''')

# Include the end-to-end fixture only in an explicit test build.
qa = src/'CanvasSmoke.swift'
if testing:
    write(qa, Path('CodexBuild/Tests/CanvasSmoke.swift').read_text())
    write(src/'DirectorSmoke.swift', Path('CodexBuild/Tests/DirectorSmoke.swift').read_text())
    write(src/'HistorySmoke.swift', Path('CodexBuild/Tests/HistorySmoke.swift').read_text())
    history = src/'CodexHistoryStore.swift'
    write(history, history.read_text().replace(
        'URL.applicationSupportDirectory.appendingPathComponent("ExcalidrawZ Codex QA",isDirectory:true)',
        'URL(fileURLWithPath:UserDefaults.standard.string(forKey:"EZTestFixtures") ?? NSTemporaryDirectory(),isDirectory:true)'
    ))
    write(src/'LinkedFolderSmoke.swift', Path('CodexBuild/Tests/LinkedFolderSmoke.swift').read_text())
    inspector = src/'InspectorPresentation.swift'
    anchor = '.modifier(ExcalidrawLibraryImporter(items: $librariesToImport))'
    write(inspector,inspector.read_text().replace(anchor,anchor+'''
        .task(id: fileState.currentActiveFile?.id) {
            Task { await CanvasSmoke.run(fileState,layoutState,fileState.codexChat,lockedContentState) }
        }'''))
for stale in set(src.glob('*.swift')) - staged:
    stale.unlink()
