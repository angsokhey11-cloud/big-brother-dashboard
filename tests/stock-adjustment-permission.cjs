const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const root=process.env.DASH_ROOT||path.join(__dirname,'..');
const read=f=>fs.readFileSync(path.join(root,f),'utf8');
const mobile=read('mobile.js'),core=read('supabase-dashboard-adapter-core-v1.3.js');
for(const f of ['mobile.js','mobile-main-menu-v3.js','mobile-main-menu-stockcontrol-v5.js','supabase-submenu-permissions.js','supabase-dashboard-adapter-core-v1.3.js'])new vm.Script(read(f));
const start=mobile.indexOf('function canRoute(route)'),end=mobile.indexOf('function availableCount()',start);
assert(start>=0&&end>start);
const ctx=vm.createContext({ROUTES:{'stock-adjustment':{tab:'stock'},'stock-keyin':{tab:'stock'}},REQUIRED_ACTION:{},profile:{user:{role:'viewer'},modules:[{moduleKey:'route.stock-keyin',canView:true,canCreate:true}]}});
vm.runInContext("const key=v=>String(v||'').toLowerCase();const isAdmin=()=>profile.user.isAdmin===true;const grantFor=k=>profile.modules.find(x=>x.moduleKey===k);"+mobile.slice(start,end),ctx);
assert(!ctx.canRoute('stock-adjustment'));assert(ctx.canRoute('stock-keyin'));ctx.profile.modules.push({moduleKey:'route.stock-adjustment',canView:true,canCreate:false});assert(ctx.canRoute('stock-adjustment'));ctx.profile.modules.pop();ctx.profile.user.isAdmin=true;assert(ctx.canRoute('stock-adjustment'));
for(const f of ['mobile.js','mobile-main-menu-v3.js','mobile-main-menu-stockcontrol-v5.js']){let s=read(f);assert.match(s,/['"]stock-adjustment['"]/);assert(s.includes('adjustment-mobile.html?embed=1&v=20270102-adjustment-permission'));assert(s.includes('Stock Adjustment requires'))}
assert(core.includes("'stock-adjustment':{module:'route.stock-adjustment',action:'view'}"));assert(read('supabase-submenu-permissions.js').includes("'stock-keyin','stock-adjustment'"));
console.log('PASS mobile route, independent View permission, default denial, admin, desktop guard and online-only access');
