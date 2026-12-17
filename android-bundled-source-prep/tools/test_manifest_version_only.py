"""Synthetic binary XML tests; no user data or signing key."""
import struct
from manifest_version_only import patch_manifest

def fixture(utf8):
    texts=["manifest","http://schemas.android.com/apk/res/android","versionCode","versionName",
           "3.0.35-bundled-dev","uses-permission","name","android.permission.INTERNET"]
    enc="utf-8" if utf8 else "utf-16-le"
    strings=b""; offsets=[]
    for t in texts:
        offsets.append(len(strings))
        b=t.encode(enc)
        strings += (bytes([len(t),len(b)])+b+b"\0" if utf8 else struct.pack("<H",len(t))+b+b"\0\0")
    strings+=b"\0"*((-len(strings))%4)
    start=28+4*len(texts)
    pool=struct.pack("<HHIIIIII",1,28,start+len(strings),len(texts),0,0x100 if utf8 else 0,start,0)+struct.pack("<"+"I"*len(texts),*offsets)+strings
    def attr(ns,key,raw,typ,value):
        return struct.pack("<IIIHBBI",ns,key,raw,8,0,typ,value)
    def node(key,attrs):
        return struct.pack("<HHIIIIIHHHHHH",0x102,16,36+len(attrs)*20,1,0xffffffff,0xffffffff,key,20,20,len(attrs),0,0,0)+b"".join(attrs)
    root=node(0,[attr(1,2,0xffffffff,0x10,30035),attr(1,3,4,3,4)])
    permission=node(5,[attr(1,6,7,3,7)])
    payload=pool+root+permission
    return struct.pack("<HHI",3,8,8+len(payload))+payload
for utf8 in (False,True):
    original=fixture(utf8)
    patched=patch_manifest(original,30045,"3.0.45-bundled-dev")
    assert len(original)==len(patched)
    assert "3.0.45-bundled-dev".encode("utf-8" if utf8 else "utf-16-le") in patched
    assert struct.pack("<I",30045) in patched
    assert sum(a!=b for a,b in zip(original,patched))==2
    for code,name in [(30035,"3.0.35-bundled-dev"),(30100,"3.0.100-bundled-dev"),(30045,"incorrect")]:
        try: patch_manifest(original,code,name)
        except AssertionError: pass
        else: raise AssertionError("Invalid version accepted")
print("PASS UTF-8 and UTF-16 version-only patches; invalid versions rejected")
