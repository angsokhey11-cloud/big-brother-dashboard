"""Prepare a source-built, unsigned security-review candidate from the exact approved web assets.
No release credentials, distribution or update-feed mutations.
"""
import hashlib,json,pathlib,re,shutil,subprocess,sys,urllib.request,zipfile
from stage_android import ROOT,REPO,STAGE,stage_native
tools=ROOT/'tools'
def digest(b):return hashlib.sha256(b).hexdigest()
def checked_vendor(name,pin,cache):
    if cache:
        b=(cache/name).read_bytes()
    else:
        req=urllib.request.Request(pin['url'],headers={'User-Agent':'BIG-BROTHER locked dependency build'})
        with urllib.request.urlopen(req,timeout=60) as r:
            assert r.url.startswith('https://')
            b=r.read(pin['size']+1)
    assert len(b)==pin['size'] and digest(b)==pin['sha256'],name+' dependency integrity mismatch'
    subprocess.run(['node','--check'],input=b,check=True)
    return b
def stage(apk,cache=None):
    raw=apk.read_bytes()
    assert digest(raw)=='f515bb5bf148640d7e525a75fa1eb150ee2cd535e0a8e60146b79c062ca68e1f','Wrong retained published APK'
    if STAGE.exists():shutil.rmtree(STAGE)
    shutil.copytree(REPO/'android-online-app',STAGE,ignore=shutil.ignore_patterns('build','.gradle','local.properties','.git'))
    app=STAGE/'app';assets=app/'src/main/assets'
    if assets.exists():shutil.rmtree(assets)
    assets.mkdir(parents=True)
    baseline={}
    with zipfile.ZipFile(apk) as z:
        assert len(z.namelist())==len(set(z.namelist())) and z.testzip() is None
        for info in z.infolist():
            if not info.filename.startswith('assets/') or info.is_dir():continue
            name=info.filename.removeprefix('assets/');p=pathlib.PurePosixPath(name)
            # These compiler-generated ART profiles must be regenerated for new native DEX.
            if name in {'dexopt/baseline.prof','dexopt/baseline.profm'}:continue
            assert not p.is_absolute() and '..' not in p.parts and '\\' not in name
            b=z.read(info);target=assets/name;target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(b);baseline[name]=digest(b)
    # Apply exact previously reviewed repair, not live PWA source.
    review=json.loads((tools/'loader-pins.json').read_text())
    assert not review['sources'] and set(review['patches'])=={'big-brother-invoice-generator/mobile.html'}
    for path,p in review['patches'].items():
        target=assets/path;assert digest(target.read_bytes())==p['before']
        subprocess.run(['patch','--batch','--fuzz=0',str(target)],input=p['diff'].encode(),check=True,capture_output=True)
        assert digest(target.read_bytes())==p['after']
    lock=json.loads((tools/'security-vendor-lock.json').read_text())
    dest=assets/'big-brother-dashboard/security-vendor';dest.mkdir()
    replacements={}
    for name,pin in lock.items():
        assert re.fullmatch(r'[A-Za-z0-9._-]+\.js',name)
        (dest/name).write_bytes(checked_vendor(name,pin,cache))
        for url in pin.get('replaces',[pin['url']]+pin.get('aliases',[])):
            replacements[url.encode()]=('/big-brother-dashboard/security-vendor/'+name).encode()
    subprocess.run(['node',str(tools/'test_security_sheetjs.cjs'),str(dest/'xlsx.full.min.js')],check=True)
    counts={u.decode():0 for u in replacements}
    expected_changes={'big-brother-invoice-generator/mobile.html'}
    for path in sorted(assets.rglob('*')):
        if not path.is_file() or path.suffix not in {'.html','.js','.mjs','.css'} or dest in path.parents:continue
        old=path.read_bytes();new=old
        for u,v in replacements.items():
            counts[u.decode()]+=new.count(u);new=new.replace(u,v)
        if new!=old:
            path.write_bytes(new);expected_changes.add(path.relative_to(assets).as_posix())
    # Rotate only static shell cache; do not clear credentials, accounting storage, or sessions.
    sw=assets/'big-brother-dashboard/sw.js';old=sw.read_text()
    new,n=re.subn(r"const CACHE='bb-mobile-shell-[^']+';", "const CACHE='bb-mobile-shell-security-review-1';",old)
    assert n==1;sw.write_text(new);expected_changes.add(sw.relative_to(assets).as_posix())
    final={p.relative_to(assets).as_posix():digest(p.read_bytes()) for p in assets.rglob('*') if p.is_file()}
    assert set(baseline)<=set(final)
    assert {n for n in baseline if baseline[n]!=final[n]}==expected_changes
    assert set(final)-set(baseline)=={f'big-brother-dashboard/security-vendor/{name}' for name in lock}
    assert all(v>0 for v in counts.values()),counts
    stage_native(app,managed_updates=True)
    # Review source must not contain an app installer or sensitive unused permissions.
    manifest=(app/'src/main/AndroidManifest.xml').read_text()
    for name in ('REQUEST_INSTALL_PACKAGES','RECORD_AUDIO','READ_CONTACTS','BLUETOOTH_CONNECT'):assert name not in manifest
    for name in ('CAMERA','ACCESS_FINE_LOCATION','ACCESS_COARSE_LOCATION','POST_NOTIFICATIONS','INTERNET'):assert name in manifest
    java=app/'src/main/java/com/bigbrother/online'
    assert 'RESOURCE_AUDIO_CAPTURE' not in (java/'MainActivity.java').read_text()
    updater=(java/'BundledUpdate.java').read_text()
    assert all(x not in updater for x in ('canRequestPackageInstalls','application/vnd.android.package-archive','ACTION_MANAGE_UNKNOWN_APP_SOURCES','FileProvider'))
    assert 'apk_updates' not in (app/'src/main/res/xml/bb_camera_paths.xml').read_text()
    (ROOT/'build/security-review-report.json').write_text(json.dumps({'baseline':30061,'unchanged_assets':len(baseline)-len(expected_changes),'changed_assets':sorted(expected_changes),'dependency_url_replacements':counts,'local_pinned_dependencies':lock,'distribution':'unsigned review only; no installation or release'},indent=2)+'\n')
    print('PASS preserved',len(baseline)-len(expected_changes),'unchanged assets;',len(expected_changes),'reviewed asset changes;',len(lock),'integrity-locked local dependencies; no self-install or microphone permission')
if __name__=='__main__':
    stage(pathlib.Path(sys.argv[1]),pathlib.Path(sys.argv[2]) if len(sys.argv)>2 else None)
