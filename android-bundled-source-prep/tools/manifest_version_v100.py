"""Patch only the two version attributes in an existing Android binary XML manifest.

No resource IDs, permissions, components, SDK attributes or other native metadata
are imported from the candidate APK. Fail closed on unexpected binary layout.
"""
import os
import struct

NO_INDEX = 0xffffffff
ANDROID_URI = "http://schemas.android.com/apk/res/android"

def patch_manifest(original, code, name, baseline_code=30035):
    data = bytearray(original)
    def u16(p): return struct.unpack_from("<H", data, p)[0]
    def u32(p): return struct.unpack_from("<I", data, p)[0]
    assert u16(0) == 3 and u16(2) == 8 and u32(4) == len(data), "Invalid AXML root"
    chunks = []
    pos = 8
    while pos < len(data):
        kind, head, size = struct.unpack_from("<HHI", data, pos)
        assert 8 <= head <= size and pos + size <= len(data), "Invalid AXML chunk"
        chunks.append((kind, pos, head, size))
        pos += size
    assert pos == len(data)
    pools = [(p,h,n) for k,p,h,n in chunks if k == 1]
    assert len(pools) == 1, "Expected one string pool"
    pool, ph, plen = pools[0]
    count, style_count, flags, strings_start, styles_start = struct.unpack_from("<IIIII", data, pool+8)
    assert ph >= 28 and ph+4*(count+style_count) <= strings_start < plen
    utf8 = bool(flags & 0x100)
    def length8(p):
        first = data[p]
        return (((first & 127)<<8)|data[p+1], p+2) if first & 128 else (first,p+1)
    def length16(p):
        first = u16(p)
        return (((first & 32767)<<16)|u16(p+2),p+4) if first & 32768 else (first,p+2)
    def slot(index):
        assert 0 <= index < count, "Invalid string index"
        p = pool + strings_start + u32(pool+ph+4*index)
        if utf8:
            chars,p = length8(p)
            size,p = length8(p)
            encoding = "utf-8"
            assert data[p+size] == 0
        else:
            chars,p = length16(p)
            size = chars*2
            encoding = "utf-16-le"
            assert u16(p+size) == 0
        assert pool <= p and p+size < pool+plen
        return p,size,encoding
    def string(index):
        if index == NO_INDEX: return None
        p,n,enc = slot(index)
        return bytes(data[p:p+n]).decode(enc)
    roots = [p for k,p,h,n in chunks if k == 0x0102 and string(u32(p+20)) == "manifest"]
    assert len(roots) == 1, "Expected one manifest root"
    root = roots[0]
    start, stride, total = struct.unpack_from("<HHH", data, root+24)
    assert stride == 20 and start >= 20
    attrs = {}
    for i in range(total):
        p = root+16+start+i*stride
        ns, key, raw = struct.unpack_from("<III", data, p)
        if string(ns) == ANDROID_URI and string(key) in ("versionCode","versionName"):
            assert string(key) not in attrs
            assert u16(p+12) == 8 and data[p+14] == 0
            attrs[string(key)] = (p,raw,data[p+15],u32(p+16))
    assert set(attrs) == {"versionCode","versionName"}
    cp, cr, ct, old_code = attrs["versionCode"]
    np, nr, nt, ni = attrs["versionName"]
    assert ct in (0x10,0x11) and cr == NO_INDEX and old_code == baseline_code, "Unexpected baseline versionCode"
    assert nt == 3 and string(ni) == f"3.0.{baseline_code-30000}-bundled-dev", "Unexpected baseline versionName"
    assert nr in (NO_INDEX,ni), "Unexpected versionName raw string"
    assert baseline_code==30099 and code==30100 and name=='3.0.100-bundled-dev', 'V100 version only'
    sp, size, enc = slot(ni)
    replacement = name.encode(enc)
    assert len(replacement)>size and style_count==0 and styles_start==0 and not flags&1, "Unexpected styled/sorted pool"
    # Ensure this string is not shared by another attribute or text node.
    refs = []
    for k,p,h,n in chunks:
        if k == 0x0102:
            st, step, cnt = struct.unpack_from("<HHH",data,p+24)
            assert step == 20
            for i in range(cnt):
                at = p+16+st+i*step
                for off in (0,4,8):
                    if u32(at+off) == ni: refs.append((at,off))
                if data[at+15] == 3 and u32(at+16) == ni: refs.append((at,16))
        elif k == 0x0104:
            assert u32(p+16) != ni, "Version string shared by text"
    assert all(at == np and off in (8,16) for at,off in refs), "Version string shared by another attribute"
    assert sum(slot(i)[0] == sp for i in range(count)) == 1, "Version string aliases another pool entry"
    assert pool < root and pool+plen <= root
    offsets=[u32(pool+ph+4*i) for i in range(count)]
    record=pool+strings_start+offsets[ni]
    assert sp-record==2
    end=sp+size+(1 if utf8 else 2)
    assert all(i==ni or not(record<=pool+strings_start+o<end) for i,o in enumerate(offsets))
    if utf8:
        assert len(name)<128 and len(replacement)<128
        encoded=bytes((len(name),len(replacement)))+replacement+b'\x00'
    else:
        encoded=struct.pack('<H',len(name))+replacement+b'\x00\x00'
    diff=len(encoded)-(end-record)
    assert diff in (1,2)
    delta=4
    data[record:end]=encoded+bytes(delta-diff)
    for i,o in enumerate(offsets):
        if o>offsets[ni]:struct.pack_into('<I',data,pool+ph+4*i,o+delta)
    struct.pack_into('<I',data,pool+4,plen+delta)
    struct.pack_into('<I',data,4,len(data))
    struct.pack_into('<I',data,cp+16+delta,code)
    # Verify non-pool binary XML metadata unmodified except versionCode.
    expected=bytearray(original[pool+plen:])
    struct.pack_into('<I',expected,cp+16-(pool+plen),code)
    assert data[pool+plen+delta:]==expected
    # Check each other indexed string record is unchanged.
    for i,o in enumerate(offsets):
        if i==ni:continue
        start=pool+strings_start+o
        stop=min([pool+strings_start+x for x in offsets if x>o]+[pool+plen])
        shift=delta if o>offsets[ni] else 0
        assert data[start+shift:stop+shift]==original[start:stop]
    assert len(data)==len(original)+delta
    print("Manifest version only:",old_code,"->",code,name)
    return bytes(data)
