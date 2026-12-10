const assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path');
const root=path.join(__dirname,'../build/android/app/src/main/assets/big-brother-ar');
const read=name=>fs.readFileSync(path.join(root,name),'utf8');
const page=read('legacy-google-v3.html');
const start=page.indexOf('function receivableDateParts(');
const end=page.indexOf('function receivableInvoiceDateSortValue(');
const begin=page.indexOf('  const invoiceDateLabel=requesting?');
const finish=page.indexOf("  $('payDate').value=today();",begin);
assert(start>=0&&end>start&&begin>=0&&finish>begin);
const render=new Function(page.slice(start,end)+';return function(currentInvoice,requesting){const el={};const $=()=>el;const money=(v,c)=>c+" "+v;'+page.slice(begin,finish)+'return el.textContent;}')();
const row={invoiceNo:'INV-12282',invoiceDate:'2026-11-06',customer:'Test',locationCode:'BTB-01',outstanding:2676000,currency:'KHR'};
assert(render(row,false).includes('INV-12282 · Invoice Date: 06-Nov-2026'));
assert(!render(row,true).includes('Invoice Date'));
assert(render({...row,invoiceDate:null},false).includes('Invoice Date: -'));
assert(read('all-receivable-mobile.html').includes('all-receivable-engine-mobile.html?embed=1&view=all&mobileSkin=1&v=20261209-receive-invoice-date2'));
assert(read('all-receivable-engine-mobile.html').includes('legacy-google-v3.html?v=20261209-receive-invoice-date2'));
assert(read('sw.js').includes("bb-ar-real-ui-v28"));
console.log('PASS bundled Receive Payment original invoice date and unchanged Direct Request');

const dash=path.join(root,'../big-brother-dashboard');
const dRead=name=>fs.readFileSync(path.join(dash,name),'utf8');
const routeRevision='20261209-receive-invoice-date2';
for(const name of ['mobile.js','mobile-main-menu-stockcontrol-v5.js']){
 const source=dRead(name);
 const line=source.split('\n').find(l=>l.includes("'ar-all':")&&l.includes('all-receivable-mobile.html'));
 assert(line&&line.includes('https://app.bigbrother.test/big-brother-ar/all-receivable-mobile.html?embed=1&v='+routeRevision),name);
 const scriptRevision=name==='mobile.js'?'20261210-auth-refresh2':routeRevision;
 assert(dRead('mobile.html').includes(name+'?v='+scriptRevision),name+' shell');
 assert(dRead('sw.js').split(name+'?v='+scriptRevision).length===3,name+' cache');
}
assert(read('all-receivable-mobile.html').includes('your-receivable-mobile.html?v='+routeRevision));
assert(read('sw.js').includes("const CURRENT_SUMMARY_VERSION='"+routeRevision+"'"));
console.log('PASS bundled dashboard routes, menu override, and loader cache versions');
