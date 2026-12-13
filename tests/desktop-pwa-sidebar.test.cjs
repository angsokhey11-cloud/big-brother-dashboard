// Regression: reserve the browser dock only in the installed Windows host.
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const script=fs.readFileSync('dashboard-sidebar-toggle-v1.js','utf8');
const loader=fs.readFileSync('index.html','utf8');
const legacy=fs.readFileSync('legacy-dashboard-v3.40.html','utf8');
function cssFor(hostname){
 const styles=[];
 const document={readyState:'loading',createElement:()=>({textContent:''}),
   head:{appendChild:style=>styles.push(style.textContent)},addEventListener(){}};
 vm.runInNewContext(script,{document,location:{hostname}});
 assert.equal(styles.length,1);
 return styles[0];
}
for(const host of ['angsokhey11-cloud.github.io','localhost','example.test']){
 const css=cssFor(host);
 assert.ok(css.includes('body.bb-sidebar-collapsed .shell-main{margin-left:0!important;width:100%!important}'));
 assert.ok(!css.includes('430px'),host+' must not reserve native browser space');
}
const native=cssFor('app.bigbrother.test');
assert.ok(native.includes('@media(min-width:1440px)'));
assert.ok(native.includes('body.bb-sidebar-collapsed #moduleWorkspace:has(#moduleFrame[data-module="invoice"])'));
assert.ok(native.includes('width:calc(100% - 430px)!important'));
assert.match(legacy,/\.module-workspace\s*\{\s*width:100%/);
assert.match(legacy,/\.module-frame\s*\{\s*display:block;\s*width:100%/);
assert.ok(loader.includes('dashboard-sidebar-toggle-v1.js?v=20261213-pwa-fullwidth1'));
console.log('PASS: PWA full width, native browser dock preserved, fresh loader URL');
