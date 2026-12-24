"""Apply only the reviewed A/R filter removal to exact published V68. No native changes."""
import argparse, copy, hashlib, json, pathlib, re, subprocess, zipfile
from manifest_version_only import patch_manifest
from verify_v68_security_baseline import BASE_SHA, check_payload, entries, require, sha
PREFIX = 'assets/big-brother-ar/'
REV = '20261224-customer-filter1'
SOURCE_REF = '3f02a90e88af8b44606918e54d41524bf7d755cc'
FILES = ('legacy-google-v3.html','index.html','your-receivable.html','all-receivable-engine-mobile.html',
         'your-receivable-mobile.html','all-receivable-mobile.html','your-receivable-mobile-cards-v1.html',
         'receivable-notification-focus-v1.js','ar-sync-bank-all-customers-v1.js','sw.js')
DIRECT = ('legacy-google-v3.html','your-receivable-mobile.html','all-receivable-mobile.html',
          'your-receivable-mobile-cards-v1.html','receivable-notification-focus-v1.js','ar-sync-bank-all-customers-v1.js')
PIN_PATH = pathlib.Path(__file__).with_name('ar-filter-v69-pins.json')
def replace(data, before, after, count=1):
    require(data.count(before)==count, 'Unexpected marker: '+before[:90].decode())
    return data.replace(before, after)
def prepare(old, source):
    result={}
    for path in DIRECT:
        result[PREFIX+path]=(source/path).read_bytes()
    # Your Receivable: retain the V68 adapter/bank assistant revisions and virtual-origin navigation.
    data=(source/'your-receivable.html').read_bytes()
    data=replace(data,b'supabase-ar-adapter.js?v=20261219-consolidation2',b'supabase-ar-adapter.js?v=20260930-invoiceid1')
    data=replace(data,b'ar-bank-assistant-v1.js?v=20261220-refund-date3',b'ar-bank-assistant-v1.js?v=20261112-bba2')
    data=replace(data,b'https://angsokhey11-cloud.github.io/big-brother-dashboard/',b'https://app.bigbrother.test/big-brother-dashboard/index.html',2)
    result[PREFIX+'your-receivable.html']=data
    # V68 has separate older All Receivable loaders. Only the three UI cache keys change.
    for path,previous in [('index.html','20261119-single-payment-scroll1'),('all-receivable-engine-mobile.html','20261215-wallet-round2')]:
        data=old[PREFIX+path]
        for asset,version in [('legacy-google-v3.html',previous),('ar-sync-bank-all-customers-v1.js','20261111-ar-bank-sync2'),('receivable-notification-focus-v1.js','20261025-notification-focus1')]:
            data=replace(data,f'{asset}?v={version}'.encode(),f'{asset}?v={REV}'.encode())
        result[PREFIX+path]=data
    # Preserve V68 service-worker network and offline policy, only advance its UI asset cache.
    data=old[PREFIX+'sw.js']
    data=replace(data,b'bb-ar-real-ui-v33-bundled-wallet-round',b'bb-ar-real-ui-v34-bundled-customer-filter')
    data=replace(data,b"const CURRENT_SUMMARY_VERSION='20261215-wallet-round2';",f"const CURRENT_SUMMARY_VERSION='{REV}';".encode())
    data=replace(data,b"'ar-bank-assistant-v1.js','ar-bank-wallet-picker-v1.js',",b"'ar-bank-assistant-v1.js','ar-bank-wallet-picker-v1.js','ar-sync-bank-all-customers-v1.js',")
    result[PREFIX+'sw.js']=data
    require(set(result)=={PREFIX+p for p in FILES},'Unexpected approved asset set')
    for p,data in result.items():
        require(p in old and old[p]!=data,'Missing/unchanged approved file '+p)
        require(b'https://angsokhey11-cloud.github.io/' not in data,'Unmapped first-party origin in '+p)
        require(not re.search(rb'searchBox|bbInvoiceSuggestions|syncCustomerFromExactInvoice|Search invoice no\.',data),'Old search in '+p)
    return result
def run(mode, baseline, source, target, extract=None):
    require(sha(baseline.read_bytes())==BASE_SHA,'Wrong released V68')
    old=entries(baseline)
    pins=json.loads(PIN_PATH.read_text())
    require(pins['source_ref']==SOURCE_REF and set(pins['assets'])==set(FILES),'Unexpected source pin')
    replacement=prepare(old,source)
    for p,record in pins['assets'].items():
        require(sha(old[PREFIX+p])==record['before'],'Unexpected V68 asset '+p)
        require(sha(replacement[PREFIX+p])==record['after'],'Unexpected new asset '+p)
        if 'source_blob' in record:
            data=(source/p).read_bytes()
            blob=hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
            require(blob==record['source_blob'],'Unexpected source blob '+p)
    changed={'AndroidManifest.xml':patch_manifest(old['AndroidManifest.xml'],30069,'3.0.69-bundled-dev',baseline_code=30068),**replacement}
    if mode=='build':
        with zipfile.ZipFile(baseline) as original,zipfile.ZipFile(target,'w',allowZip64=False) as out:
            for info in original.infolist():
                out.writestr(copy.copy(info),changed.get(info.filename,original.read(info.filename)))
    new=entries(target)
    require(set(old)==set(new),'APK entry set changed')
    require({n for n in old if old[n]!=new[n]}==set(changed),'Unexpected APK contents changed')
    for n,d in changed.items():require(new[n]==d,'Unexpected asset bytes '+n)
    check_payload(baseline,target,30069)
    if extract:
        extract.mkdir(parents=True,exist_ok=True)
        for p in FILES:(extract/p).write_bytes(new[PREFIX+p])
        # Check only the approved UI assets. Existing native and all other entries are byte-identical.
        for p in FILES:
            d=new[PREFIX+p]
            if p.endswith('.js'):subprocess.run(['node','--check'],input=d,check=True)
            else:
                for script in re.finditer(rb'<script\b([^>]*)>([\s\S]*?)</script\s*>',d,re.I):
                    if re.search(rb'\bsrc\s*=',script[1]):continue
                    subprocess.run(['node','--check'],input=script[2],check=True)
    print('PASS exact V68 to V69: ten A/R UI assets + manifest version only; all other entries byte-identical')
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('mode',choices=['build','audit'])
    for n in ('baseline','source','target'):p.add_argument(n,type=pathlib.Path)
    p.add_argument('--extract',type=pathlib.Path)
    a=p.parse_args();run(a.mode,a.baseline,a.source,a.target,a.extract)
