"""Reviewed Invoice History-only native web update; V70 native baseline unchanged."""
import copy,json,pathlib,subprocess,sys,tempfile,zipfile
from verify_v70_security_baseline import entries,sha,require,check_payload,patch_manifest
HERE=pathlib.Path(__file__).resolve().parent
SOURCE='fd17910270ad1aedfd877b1b18b4b8a00ca72c5b'
V84_SHA='9d04b2e26327205a23d3bc1478ac888a72da7bba73d004839d87a0a461b3d8ca'
FILES=['index.html','invoice-history-all.html','invoice-history-mobile.html','legacy-google-v4.6.3.html','invoice-history-registered-wallet-v1.js','invoice-history-add-product-v1.js','invoice-history-cancellation-v1.js','supabase-history-adapter.js','supabase-history-all-adapter.js','supabase-history-mobile-adapter.js','history-digital-original-v1.js']
PREFIX='assets/invoice-history/'
def git(folder,*args):
    return subprocess.check_output(['git','-C',str(folder),*args])
def source_files(folder):
    return {file:git(folder,'show',SOURCE+':'+file) for file in FILES}
def transform(name,original,source):
    text=source.decode('utf-8')
    text=text.replace('https://angsokhey11-cloud.github.io','https://app.bigbrother.test').replace('//angsokhey11-cloud.github.io','//app.bigbrother.test')
    if name=='legacy-google-v4.6.3.html':
        vendor='https://cdnjs.cloudflare.com/ajax/libs/html2canvas/1.4.1/html2canvas.min.js'
        require(text.count(vendor)==1,'Unexpected invoice renderer dependency')
        text=text.replace(vendor,'/big-brother-dashboard/vendor/html2canvas.min.js')
        anchor='<script src="/big-brother-dashboard/vendor/html2canvas.min.js"></script>'
        require(text.count(anchor)==1,'Missing local renderer')
        text=text.replace(anchor,anchor+'\n<script src="/big-brother-ar/receivable-file-actions-v1.js"></script>')
        # Keep the existing Android save/share bridge, including the approved native file handling.
        start='  async function saveHistoryInvoiceToDevice(event){'
        end='  function closeRowActions(){'
        before=original.decode('utf-8')
        require(text.count(start)==1 and text.count(end)==1 and before.count(start)==1 and before.count(end)==1,'Native file bridge anchors changed')
        text=text[:text.index(start)]+before[before.index(start):before.index(end)]+text[text.index(end):]
        require('window.BBNativePrint.postMessage' in text and 'window.BBARFileActionsV1.saveMany(files)' in text and 'window.BBARFileActionsV1.share(files' in text,'Native print/file bridge missing')
    return text.encode('utf-8')
def build(base,current,target,src,review=False):
    if not review:require(sha(current.read_bytes())==V84_SHA,'Wrong signed V84 package')
    old,recent=entries(base),entries(current)
    def delta(data):return {k:{'before':sha(old[k]) if k in old else None,'after':sha(v)} for k,v in data.items() if k!='AndroidManifest.xml' and old.get(k)!=v}
    check_payload(base,current,30084,delta(recent))
    updates={}; pins=[]
    for name in FILES:
        key=PREFIX+name
        orig=recent.get(key,b'')
        data=transform(name,orig,src[name])
        updates[key]=data
        pins.append({'path':name,'before':sha(orig) if key in recent else None,'source':sha(src[name]),'after':sha(data)})
    if review:
        (HERE/'invoice-history-v85-pins.json').write_text(json.dumps(pins,indent=2)+'\n')
    else:
        require(pins==json.loads((HERE/'invoice-history-v85-pins.json').read_text()),'Reviewed native source hash mismatch')
    updates['AndroidManifest.xml']=patch_manifest(old['AndroidManifest.xml'],30085,'3.0.85-bundled-dev',baseline_code=30070)
    with zipfile.ZipFile(current) as orig,zipfile.ZipFile(target,'w',allowZip64=False) as out:
        for info in orig.infolist():
            out.writestr(copy.copy(info),updates.pop(info.filename,orig.read(info)))
        for key,data in updates.items():
            require(key==PREFIX+'invoice-history-cancellation-v1.js','Unexpected new file '+key)
            out.writestr(key,data,compress_type=zipfile.ZIP_DEFLATED)
    d=delta(entries(target));pathlib.Path('delta.json').write_text(json.dumps(d))
    check_payload(base,target,30085,d)
    print('PASS reviewed 11-file Invoice History update; Android print, save/share, and security baseline preserved')
if __name__=='__main__':
    base,current,target=map(pathlib.Path,sys.argv[1:4])
    if len(sys.argv)>4 and sys.argv[4]=='--review-local':
        folder=pathlib.Path(sys.argv[5]);build(base,current,target,{name:(folder/name).read_bytes() for name in FILES},True)
    else:
        with tempfile.TemporaryDirectory() as temp:
            folder=pathlib.Path(temp);git(folder,'init','-q');git(folder,'remote','add','origin','https://github.com/angsokhey11-cloud/invoice-history.git');git(folder,'fetch','-q','--depth=1','origin',SOURCE)
            require(git(folder,'rev-parse','FETCH_HEAD').decode().strip()==SOURCE,'Source revision mismatch')
            build(base,current,target,source_files(folder))
