const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const root=path.resolve(__dirname,'..');
for(const sub of ['','offline-test']){
 const dir=path.join(root,sub),read=f=>fs.readFileSync(path.join(dir,f),'utf8');
 const shell=read('mobile.html'),sw=read('sw.js'),pwa=read('pwa-install.js');
 const v=shell.match(/mobile-main-menu-stockcontrol-v5\.js\?v=(bbui-[a-f0-9]{16})/)[1];
 assert(sw.includes((sub?'bb-mobile-preview-shell-':'bb-mobile-shell-')+v));
 for(const n of ['mobile.js','mobile-main-menu-stockcontrol-v5.js','mobile-sales-support-home.js']){
  assert(shell.includes(n+'?v='+v));
  const refs=[...sw.matchAll(new RegExp(n.replaceAll('.','\\.')+'\\?v=([\\w.-]+)','g'))].map(m=>m[1]);
  assert(refs.length>=2&&refs.every(x=>x===v),n+' stale service worker reference');
 }
 assert(sw.includes('mobile-main-menu-v3.js?v='+v));assert(pwa.includes('mobile-main-menu-v3.js?v='+v));
 for(const n of ['mobile.js','mobile-main-menu-stockcontrol-v5.js','mobile-main-menu-v3.js']){
  assert(read(n).includes('big-brother-invoice-generator/mobile.html?embed=1&v=20261229-customer-cache1'));
  assert(read(n).includes('big-brother-stock-managemenet/mobile.html?embed=1&v=20261230-damage-expiry1'));
 }
 assert(read('index.html').includes('big-brother-invoice-generator/?embed=1&v=20261229-customer-cache1'));
 console.log('PASS',sub||'main','consistent menu, service worker, fallback and Invoice route versions');
}
