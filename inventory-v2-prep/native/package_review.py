"""Build ephemeral native packages and verify their payload without releasing or running them."""
import copy
import os
from pathlib import Path
import re
import subprocess
import sys
import zipfile

def run(*args, **kw):
    return subprocess.run(args, check=True, **kw)

def android_review(apk, base, manifest, work):
    updates={'assets/'+x['repository']+'/'+x['path']:(base/x['repository']/x['path']).read_bytes() for x in manifest}
    unsigned=work/'inventory-v2-unsigned.apk'
    aligned=work/'inventory-v2-aligned-unsigned.apk'
    # Remove old signing metadata. Do not use the permanent key or change
    # the manifest, package identity, version, native code or permissions.
    def signing(path):
        return bool(re.fullmatch(r'META-INF/(?:MANIFEST\.MF|[^/]+\.(?:SF|RSA|DSA|EC))', path, re.I))
    with zipfile.ZipFile(apk) as original, zipfile.ZipFile(unsigned, 'w', allowZip64=False) as output:
        assert len(original.namelist())==len(set(original.namelist()))
        remaining=updates.copy()
        for info in original.infolist():
            if signing(info.filename):
                continue
            output.writestr(copy.copy(info),remaining.pop(info.filename,original.read(info)))
        for path,data in remaining.items():
            output.writestr(path,data,compress_type=zipfile.ZIP_DEFLATED)
    tools=Path(os.environ['ANDROID_HOME'])/'build-tools'/'35.0.0'
    run(tools/'zipalign','-P','16','-f','4',unsigned,aligned)
    run(tools/'zipalign','-c','-P','16','4',aligned)
    with zipfile.ZipFile(apk) as original, zipfile.ZipFile(aligned) as candidate:
        assert candidate.testzip() is None
        assert len(candidate.namelist())==len(set(candidate.namelist()))
        assert set(candidate.namelist())==({name for name in original.namelist() if not signing(name)}|updates.keys())
        for name in candidate.namelist():
            assert candidate.read(name)==(updates[name] if name in updates else original.read(name)),name
    for command in ('badging','permissions'):
        a=subprocess.check_output([tools/'aapt','dump',command,apk])
        b=subprocess.check_output([tools/'aapt','dump',command,aligned])
        assert a==b,command
    # A modified unsigned APK must never be offered as an actual update.
    assert subprocess.run([tools/'apksigner','verify',aligned],capture_output=True).returncode!=0
    print('PASS Android aligned unsigned package; exact native payload, manifest, permissions and 44 updated files')

def windows_review(desktop,base,manifest):
    run(sys.executable,'-m','pip','install','--disable-pip-version-check','pillow==11.3.0',cwd=desktop)
    run(sys.executable,'tools/create_icon.py',cwd=desktop)
    dest=desktop/'publish-review'
    # No signing, no updater initialization, no actual application execution.
    run('dotnet','publish','src/BBDesktop.csproj','--configuration','Release','--runtime','win-x64','--self-contained','true','--output',dest,'-p:DebugType=None','-p:DebugSymbols=false',cwd=desktop)
    for name in ['BIG-BROTHER-Desktop.exe','Microsoft.Windows.SDK.NET.dll','Microsoft.Web.WebView2.Wpf.dll','update-source.json']:
        assert (dest/name).is_file(),name
    assert len([p for p in (dest/'web').iterdir() if p.is_dir()])==32
    for entry in manifest:
        rel=Path(entry['repository'])/entry['path']
        assert (dest/'web'/rel).read_bytes()==(base/rel).read_bytes(),str(rel)
    print('PASS Windows self-contained native application; 32 modules and 44 exact candidate assets')
    # The installer is isolated under its own pack ID and review channel. It
    # is never uploaded and must not be used to upgrade an installed app.
    tool_dir=desktop/'review-installer-tool'
    run('dotnet','tool','install','vpk','--tool-path',tool_dir,'--version','1.2.161',cwd=desktop)
    output=desktop/'installer-review'
    run(tool_dir/'vpk.exe','pack','--packId','BigBrother.InventoryV2.Review',
        '--packVersion','0.3.91','--packDir',dest,'--mainExe','BIG-BROTHER-Desktop.exe',
        '--runtime','win-x64','--channel','review','--packAuthors','BIG BROTHER',
        '--packTitle','BIG BROTHER Inventory V2 Review','--framework','webview2',
        '--icon',desktop/'build/icon/big-brother.ico','--outputDir',output,'--noPortable',cwd=desktop)
    setup=list(output.glob('*Setup.exe'))
    assert len(setup)==1 and setup[0].read_bytes()[:2]==b'MZ'
    full=list(output.glob('*-full.nupkg'))
    assert len(full)==1
    with zipfile.ZipFile(full[0]) as packaged:
        names=packaged.namelist()
        for entry in manifest:
            rel=entry['repository']+'/'+entry['path']
            matches=[n for n in names if n.endswith('/web/'+rel)]
            assert len(matches)==1,rel
            assert packaged.read(matches[0])==(base/rel).read_bytes(),rel
    print('PASS isolated Windows review Setup.exe and full installer package; no release signing or upload')
