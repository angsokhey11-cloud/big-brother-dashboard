"""Strict V102 -> V103 cash shortage list and earnings overlay."""
from pathlib import Path
import json,re,hashlib
OPS=json.loads(Path(__file__).with_name("cash_shortage_v103_assets.json").read_text(encoding="utf-8"))
A="big-brother-admin-work/"; S="big-brother-staff-relation/"; D="big-brother-dashboard/"
REV=OPS["rev"]; CACHE=OPS["cache"]
def one(s,old,new,rel):
    if s.count(old)!=1: raise ValueError("Unexpected anchor "+rel+": "+repr(old[:100]))
    return s.replace(old,new,1)
def patch_assets(read):
    out={}
    for rel,expected in OPS['pins'].items():
        data=read(rel.removeprefix('assets/'))
        assert hashlib.sha256(data.encode('utf-8')).hexdigest()==expected, 'Historical reviewed asset changed: '+rel
    for rel,value in OPS['replace'].items(): out[rel]=value
    for rel,value in OPS['append'].items(): out[rel]=read(rel)+value
    rel=A+"staff-request.html"; s=read(rel)
    s=one(s,"'driverAllowanceCount']","'driverAllowanceCount','bbShortageCount']",rel)
    s=one(s,'.tab.bb-shortage-action{','body:not(.bb-staff-request-mobile) #tab-shortage .bb-mr-list-header{display:none}.tab.bb-shortage-action:not(.active){',rel)
    s=one(s,'type="button" aria-haspopup="dialog">Cash Shortages','type="button">Cash Shortages',rel)
    s=one(s,'BB_STAFF_REQUEST_CORE_BUILD="20270101-review2"','BB_STAFF_REQUEST_CORE_BUILD="'+REV+'"',rel)
    s=one(s,'staff-request-cash-settlement-v1.js?v=20270101-review2','staff-request-cash-settlement-v1.js?v='+REV,rel)
    out[rel]=s
    for name in ('index.html','staff-request-mobile.html','staff-request-v2.html'):
        rel=A+name;s=read(rel);assert '20270101-review2' in s,rel
        out[rel]=s.replace('20270101-review2',REV)
    rel=A+"staff-request-mobile-v1.js";out[rel]=one(read(rel),*OPS['mobileAnchor'],rel)
    for name in ('index.html','mobile.html'):
        rel=S+name;s=read(rel)
        for file in ('staff-relation.js','staff-relation.css'):
            s,n=re.subn(r'('+re.escape(file)+r'\?v=)[^"]+',lambda m:m.group(1)+REV,s)
            assert n==1,rel+file
        out[rel]=s
    for name in ('index.html','mobile.js','mobile-main-menu-v3.js','mobile-main-menu-stockcontrol-v5.js','mobile-sales-support-home.js','mobile.html','pwa-install.js','sw.js'):
        rel=D+name;s=read(rel)
        t=re.sub(r'(big-brother-admin-work/(?:index\.html|staff-request-mobile\.html)?\?embed=1(?:&view=staff-request)?(?:&desktop=1)?&v=)[\w.-]+',lambda m:m.group(1)+REV,s)
        t=re.sub(r'(big-brother-staff-relation/(?:mobile|index)\.html\?embed=1&v=)[\w.-]+',lambda m:m.group(1)+REV,t)
        if name in ('mobile.html','pwa-install.js','sw.js'):
            t=t.replace('bbui-20270102d0000001',CACHE)
        if s!=t:out[rel]=t
    assert D+'sw.js' in out and CACHE in out[D+'sw.js']
    assert D+'mobile.js' in out and REV in out[D+'mobile.js']
    assert D+'index.html' in out and REV in out[D+'index.html']
    return out
