"""Stage exact published V69 assets, with the owner-authorized native updater only."""
import hashlib, pathlib, re, shutil, subprocess, sys, zipfile
from stage_android import ROOT, REPO, STAGE, stage_native

V69_SHA = "28754daae56883d02f62d00b5b35d677fe09237462cc2309cf9d083062a14b06"
PROFILES = {"assets/dexopt/baseline.prof", "assets/dexopt/baseline.profm"}
PERMISSION = "android.permission.REQUEST_INSTALL_PACKAGES"

def require(value, message):
    if not value:
        raise ValueError(message)

def entries(apk):
    with zipfile.ZipFile(apk) as z:
        require(z.testzip() is None and len(z.namelist()) == len(set(z.namelist())), "Damaged or duplicate APK")
        return {n: z.read(n) for n in z.namelist() if not n.endswith("/")}

def reference(apk):
    require(hashlib.sha256(apk.read_bytes()).hexdigest() == V69_SHA, "Wrong V69 published signed APK")
    return entries(apk)

def replace_once(text,old,new):
    require(text.count(old)==1,"Unexpected source delta: "+old)
    return text.replace(old,new,1)

def stage(apk):
    original = reference(apk)
    if STAGE.exists():
        shutil.rmtree(STAGE)
    shutil.copytree(REPO/"android-online-app", STAGE, ignore=shutil.ignore_patterns("build",".gradle","local.properties",".git"))
    app = STAGE/"app"
    assets = app/"src/main/assets"
    if assets.exists():
        shutil.rmtree(assets)
    assets.mkdir(parents=True)
    for name, data in original.items():
        if not name.startswith("assets/") or name in PROFILES:
            continue
        p = pathlib.PurePosixPath(name.removeprefix("assets/"))
        require(not p.is_absolute() and ".." not in p.parts and chr(92) not in str(p), "Invalid asset path")
        dest = assets/p
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data)
    stage_native(app, managed_updates=True)
    java = app/"src/main/java/com/bigbrother/online"
    shutil.copy2(ROOT/"android/InAppDeliveryUpdate.java", java/"BundledUpdate.java")
    for name in ("InAppUpdateCatalog.java","VerifiedUpdatePayload.java"):
        shutil.copy2(ROOT/"android"/name, java/name)
    manifest = app/"src/main/AndroidManifest.xml"
    original_manifest=manifest.read_text()
    require(PERMISSION not in original_manifest and "RECORD_AUDIO" not in original_manifest,"Unexpected hardened baseline permission")
    manifest.write_text(replace_once(original_manifest,'    <uses-permission android:name="android.permission.INTERNET"/>','    <uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="'+PERMISSION+'"/>'))
    paths=app/"src/main/res/xml/bb_camera_paths.xml"
    original_paths=paths.read_text()
    require("apk_updates" not in original_paths,"Unexpected APK provider path")
    paths.write_text(replace_once(original_paths,"</paths>",'    <cache-path name="apk_updates" path="apk_updates/"/>\n</paths>'))
    print("PASS exact V69 accounting payload staged with hardened V63 native shell plus reviewed updater and narrow installer permission/provider path")

def contains_string(data,name):
    return any(name.encode(e) in data for e in ("utf-8","utf-16-le"))

def xmltree(aapt,apk,path):
    raw=subprocess.check_output([str(aapt),"dump","xmltree",str(apk),path],text=True)
    return [re.sub(r" \(line=\d+\)$","",line.rstrip()) for line in raw.splitlines() if line.strip()]

def remove_element(lines,element,required_attrs):
    """Remove one exact added element with exact named attributes, retaining every other line."""
    matches=[]
    for i,line in enumerate(lines):
        if line.strip()!="E: "+element: continue
        indentation=len(line)-len(line.lstrip())
        end=i+1
        while end<len(lines) and len(lines[end])-len(lines[end].lstrip())>indentation: end+=1
        attrs=lines[i+1:end]
        if len(attrs)==len(required_attrs) and all(any(re.search(r"\b"+re.escape(k)+r"(?:\(0x[0-9a-fA-F]+\))?=\""+re.escape(v)+r'\"(?: \(Raw: \"'+re.escape(v)+r'\"\))?$',a.strip()) for a in attrs) for k,v in required_attrs.items()):
            matches.append((i,end))
    require(len(matches)==1,"Missing or ambiguous exact added element: "+element)
    i,j=matches[0]
    return lines[:i]+lines[j:]

def no_version(lines):
    return [x for x in lines if not re.match(r"\s*A: android:version(?:Code|Name)\(",x)]

def audit(apk,candidate,aapt):
    original,current=reference(apk),entries(candidate)
    candidates=[n for n,b in original.items() if n.startswith("res/") and n.endswith(".xml") and contains_string(b,"invoice_camera") and contains_string(b,"invoice_exports")]
    require(len(candidates)==1,"Cannot identify exact existing private FileProvider resource")
    provider=candidates[0]
    def allowed_delta(n):
        return n in ("AndroidManifest.xml",provider) or n in PROFILES or re.fullmatch(r"classes\d*\.dex",n) is not None
    require({n for n in original if not allowed_delta(n)} == {n for n in current if not allowed_delta(n)},"Unexpected entries outside scoped changes")
    for name,data in original.items():
        if not allowed_delta(name):
            require(current[name]==data,"Unexpected payload change: "+name)
    require(PROFILES<=current.keys() and "classes.dex" in current and provider in current,"Missing native output")
    require(no_version(xmltree(aapt,apk,"AndroidManifest.xml"))==no_version(remove_element(xmltree(aapt,candidate,"AndroidManifest.xml"),"uses-permission",{"android:name":PERMISSION})),"Unexpected manifest change other than version and requested install permission")
    require(xmltree(aapt,apk,provider)==remove_element(xmltree(aapt,candidate,provider),"cache-path",{"name":"apk_updates","path":"apk_updates/"}),"Unexpected FileProvider path change")
    dex=b"".join(data for name,data in current.items() if re.fullmatch(r"classes\d*\.dex",name))
    for marker in (b"BBNativeAppUpdate",b"Unexpected update destination",b"Download & Update",b"Update downloaded and verified.",b"APK size or checksum mismatch",b"android.intent.action.INSTALL_PACKAGE",b"apk_updates",b"c27ddbafc45c108113e3401b64a603dd1f792fbfada8c53a355465c42643ce7c"):
        require(marker in dex,"Missing reviewed updater marker: "+str(marker))
    print("PASS V69 accounting assets, resources table, libraries and non-updater XML exact; only scoped provider path, manifest permission/version, DEX/profiles allowed")

if __name__=="__main__":
    command,apk,*args=sys.argv[1:]
    if command=="stage":
        stage(pathlib.Path(apk))
    elif command=="audit":
        audit(pathlib.Path(apk),pathlib.Path(args[0]),pathlib.Path(args[1]))
    else:
        raise ValueError("Unknown command")
