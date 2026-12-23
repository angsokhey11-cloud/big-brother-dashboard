"""Stage exact signed V67 accounting assets and V63 native source, adding browser delivery only."""
import hashlib, pathlib, re, shutil, sys, zipfile
from stage_android import ROOT, REPO, STAGE, stage_native
from manifest_version_only import patch_manifest

V67_SHA = "36eba80e3478818af2ef3cf148e3b897ca0b5bd9ee243a0bd143b365170e5cb4"
PROFILES = {"assets/dexopt/baseline.prof", "assets/dexopt/baseline.profm"}

def require(value, message):
    if not value:
        raise ValueError(message)

def entries(apk):
    with zipfile.ZipFile(apk) as z:
        require(z.testzip() is None and len(z.namelist()) == len(set(z.namelist())), "Damaged or duplicate APK")
        return {n: z.read(n) for n in z.namelist() if not n.endswith("/")}

def reference(apk):
    require(hashlib.sha256(apk.read_bytes()).hexdigest() == V67_SHA, "Wrong V67 signed assessment")
    return entries(apk)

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
    shutil.copy2(ROOT/"android/BrowserDeliveryUpdate.java", java/"BundledUpdate.java")
    shutil.copy2(ROOT/"android/UpdateCatalog.java", java/"UpdateCatalog.java")
    manifest = (app/"src/main/AndroidManifest.xml").read_text()
    require(all(x not in manifest for x in ("REQUEST_INSTALL_PACKAGES","RECORD_AUDIO")), "Installer or audio permission")
    require("apk_updates" not in (app/"src/main/res/xml/bb_camera_paths.xml").read_text(), "APK provider path")
    updater = (java/"BundledUpdate.java").read_text()
    require(all(x not in updater for x in ("canRequestPackageInstalls","application/vnd.android.package-archive","ACTION_MANAGE_UNKNOWN_APP_SOURCES","FileProvider","DownloadManager","PackageInstaller")), "Unexpected installation code")
    require(updater.count("a.startActivity(intent)") == 1, "Unexpected external intent path")
    print("PASS V67 exact accounting payload staged with V63 managed native shell, two reviewed updater source files only")

def audit(apk, candidate):
    original, current = reference(apk), entries(candidate)
    require(current["AndroidManifest.xml"] == patch_manifest(original["AndroidManifest.xml"], 30068, "3.0.68-bundled-dev", baseline_code=30067), "Unexpected native manifest change")
    def allowed_delta(n):
        return n == "AndroidManifest.xml" or n in PROFILES or re.fullmatch(r"classes\d*\.dex", n) is not None
    require({n for n in original if not allowed_delta(n)} == {n for n in current if not allowed_delta(n)}, "Unexpected entry changes outside native DEX/profiles/manifest")
    for name,data in original.items():
        if not allowed_delta(name):
            require(current[name] == data, "Unexpected payload change: "+name)
    require(PROFILES <= current.keys() and "classes.dex" in current, "Missing native output")
    dex = b"".join(data for name,data in current.items() if re.fullmatch(r"classes\d*\.dex", name))
    for marker in (b"BBNativeAppUpdate", b"Unexpected update destination", b"Download update", b"android.intent.category.BROWSABLE"):
        require(marker in dex, "Missing updater marker: "+str(marker))
    for marker in (b"canRequestPackageInstalls",b"application/vnd.android.package-archive",b"ACTION_MANAGE_UNKNOWN_APP_SOURCES",b"apk_updates"):
        require(marker not in dex, "Unexpected installer marker: "+str(marker))
    print("PASS exact V67 accounting assets, static resources and libraries; only manifest/DEX/generated profiles allowed")

if __name__ == "__main__":
    command, apk, *args = sys.argv[1:]
    if command == "stage":
        stage(pathlib.Path(apk))
    elif command == "audit":
        audit(pathlib.Path(apk), pathlib.Path(args[0]))
    else:
        raise ValueError("Unknown command")
