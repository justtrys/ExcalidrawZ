"""Fetch the immutable source revisions pinned in ExcalidrawZ's Xcode workspace."""
import concurrent.futures, hashlib, json, pathlib, re, subprocess, tarfile
root = pathlib.Path('.build/native/packages')
root.mkdir(parents=True, exist_ok=True)
pins = json.loads(pathlib.Path('ExcalidrawZ.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved').read_text())['pins']
def download(pin):
    name = pin['identity']
    rev = pin['state']['revision']
    repo = pin['location'].removeprefix('https://github.com/').removesuffix('.git')
    dest = root / name
    marker = dest / '.revision'
    archive = root / (name + '.tgz')
    if marker.exists() and marker.read_text() == rev and archive.exists(): return
    print('fetch', name, flush=True)
    subprocess.run(['curl','--retry','3','--max-time','140','-fsSL','https://codeload.github.com/'+repo+'/tar.gz/'+rev,'-o',archive],check=True)
    dest.mkdir(exist_ok=True)
    subprocess.run(['tar','-xf',archive,'--strip-components=1','-C',dest],check=True)
    marker.write_text(rev)
    print('ok',name,flush=True)
with concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
    list(pool.map(download,(pin for pin in pins if pin['identity'] != 'sparkle')))

# Binary packages pinned by the downloaded manifests.
def binary(dep):
    name, url, checksum = dep
    dest = root / name
    archive = dest / 'artifact.zip'
    if not archive.exists() or hashlib.sha256(archive.read_bytes()).hexdigest() != checksum:
        subprocess.run(['curl','--retry','3','--max-time','180','-fsSL',url,'-o',archive],check=True)
        if hashlib.sha256(archive.read_bytes()).hexdigest() != checksum:
            raise ValueError('Checksum mismatch: '+name)
    subprocess.run(['ditto','-x','-k',archive,dest],check=True)
    print('verified',name,flush=True)
bins = []
for name in ['microsoft-authentication-library-for-objc','xcstrings-tool-plugin']:
    # prepare.py redirects the extracted manifests to local targets. Read
    # immutable originals so a second build performs the same checks.
    with tarfile.open(root / (name + '.tgz')) as tgz:
        manifest = next(entry for entry in tgz if re.fullmatch('[^/]+/Package.swift',entry.name))
        data = tgz.extractfile(manifest).read().decode()
    checksum = re.search(r'"([0-9a-f]{64})"',data)[1]
    url = re.search(r'"(https://github.com/[^"]+\.zip)"',data)[1]
    bins.append((name,url,checksum))
with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
    list(pool.map(binary,bins))
