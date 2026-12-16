// Regression: native docking controls the viewport; the dashboard never reserves fixed browser space.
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
for(const host of ['angsokhey11-cloud.github.io','localhost','example.test','app.bigbrother.test']){
 const css=cssFor(host);
 assert.ok(css.includes('body.bb-sidebar-collapsed .shell-main{margin-left:0!important;width:100%!important}'));
 assert.ok(!css.includes('430px'),host+' must not reserve native browser space');
}
const native=cssFor('app.bigbrother.test');
assert.ok(native.includes('@media screen and (min-width:721px)'));
assert.ok(native.includes('#moduleWorkspace:not([hidden]){width:100%!important;max-width:100%!important;min-width:0!important'));
assert.ok(native.includes('#moduleFrame{display:block;width:100%!important;max-width:100%!important;min-width:0!important;height:100%!important}'));
assert.ok(script.includes('function bindFunctionFit()'));
assert.ok(script.includes('bbAccountingViewportFitV1'));
assert.match(legacy,/\.module-workspace\s*\{\s*width:100%/);
assert.match(legacy,/\.module-frame\s*\{\s*display:block;\s*width:100%/);
assert.match(loader,/dashboard-sidebar-toggle-v1\.js\?v=[^"']+/);
assert.match(loader,/big-brother-daily-sale-summary\/\?embed=1&v=20261217-(?:fast-summary3|wide-preview4)/);
console.log('PASS: PWA full width, native viewport remains fluid, fresh loader URL');
