const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const root=process.env.SWAP_ROOT||path.join(__dirname,'..');
const src=fs.readFileSync(path.join(root,'adjustment.html'),'utf8');
const mobile=fs.readFileSync(path.join(root,'adjustment-mobile.html'),'utf8');
assert(mobile.includes('adjustment.html?v=20270102-adjustment-permission'));
const elig=src.slice(src.indexOf('function swapEligible('),src.indexOf('function searchProducts('));
const totals=src.slice(src.indexOf('function swapTotals('),src.indexOf('function setDirection('));
const render=src.slice(src.indexOf('function renderLines('),src.indexOf('function renderRecent('));
const products=[
 {productCode:'MIL001',productName:'Barista',swapGroupCode:'MIL-1L-GRP',swapCost:1.159424,swapCostSource:'CURRENT_CARRYING_COST',warehouseQty:2513,warehousePurchased:2513},
 {productCode:'MIL002',productName:'Pure',swapGroupCode:'MIL-1L-GRP',swapCost:1.094902,swapCostSource:'CURRENT_CARRYING_COST',warehouseQty:140,warehousePurchased:140},
 {productCode:'OTHER',swapGroupCode:'KIR-2L-GRP',swapCost:1.159424,swapCostSource:'CURRENT_CARRYING_COST',warehouseQty:50,warehousePurchased:50},
 {productCode:'BAD',swapGroupCode:'MIL-1L-GRP',swapCost:0,warehouseQty:5},
 {productCode:'EMPTY',swapGroupCode:'MIL-1L-GRP',swapCost:1.11,swapCostSource:'UNIFORM_PURCHASE_HISTORY',warehouseQty:0},
 {productCode:'SAME',swapGroupCode:'MIL-1L-GRP',swapCost:1.159424,swapCostSource:'CURRENT_CARRYING_COST',warehouseQty:50,warehousePurchased:50},
 {productCode:'THIRD',swapGroupCode:'MIL-1L-GRP',swapCost:1.165,swapCostSource:'CURRENT_CARRYING_COST',warehouseQty:30,warehousePurchased:30}
];
const elements={};const $=id=>elements[id]??(elements[id]={textContent:'',innerHTML:'',style:{},disabled:false});
const ctx=vm.createContext({snapshot:{inventoryCostVersion:2,canCreateAdjustment:true,products},lines:[],direction:'OUT',saving:false,EPS:0.000001,$,qty:n=>String(n),money:n=>'$'+Number(n).toFixed(2),esc:x=>String(x??'')});
vm.runInContext("const num=v=>Number(v||0);const v2=()=>+snapshot?.inventoryCostVersion===2;const balance=p=>num(v2()?p?.warehouseQty:p?.warehousePurchased);"+elig+totals+render,ctx);
const line=(p,d,q)=>({...p,averageCost:p.swapCost,direction:d,qty:q,beforeQty:p.warehouseQty,afterQty:p.warehouseQty+(d==='OUT'?-q:q),expiryParts:[{expiryDate:'2027-01-21',qty:q}]});
const [a,b,other,bad,empty,same,third]=products;
assert(ctx.swapEligible(a));assert(!ctx.swapEligible(empty));ctx.lines=[line(a,'OUT',21)];ctx.direction='IN';
assert(ctx.swapEligible(b));assert(ctx.swapEligible(empty));assert(!ctx.swapEligible(other));assert(!ctx.swapEligible(a));assert(!ctx.swapEligible(bad));
ctx.lines.push(line(b,'IN',21));assert(ctx.swapLinesValid());let t=ctx.swapTotals();assert(t.balanced);assert.equal(t.bookedOutValue,24.35);assert.equal(t.transferCost,1.159424);ctx.renderLines();assert(!elements.saveBtn.disabled);assert.match(elements.valueBalance.textContent,/Difference \$0.00/);assert.match(elements.lines.innerHTML,/-24\.35/);
ctx.lines[1].qty=20;assert(!ctx.swapTotals().balanced);ctx.lines[1].qty=21;ctx.lines[0].qty=3000;assert(!ctx.swapLinesValid());ctx.lines[0].qty=21;
ctx.lines[0].swapCost=1;assert(!ctx.swapLinesValid());ctx.lines[0].swapCost=a.swapCost;
ctx.lines[1]=line(other,'IN',21);assert(!ctx.swapLinesValid());ctx.lines[1]=line(b,'IN',21);
ctx.snapshot.inventoryCostVersion=1;assert(!ctx.swapLinesValid());ctx.lines=[line(a,'OUT',21),line(same,'IN',21)];assert(ctx.swapLinesValid());
ctx.snapshot.inventoryCostVersion=2;ctx.lines=[line(a,'OUT',1),line(third,'OUT',1),line(b,'IN',2)];t=ctx.swapTotals();assert(t.balanced);assert.equal(t.bookedOutValue,2.32);ctx.renderLines();assert.match(elements.valueBalance.textContent,/OUT \$2.32.*IN \$2.32/);
assert(src.includes('Same active product group only. Different known average costs are allowed'));
console.log('PASS V2 same-group unequal costs, weighted receipt, quantity/value matching, multi-source rounding, stale basis and legacy strict guard');

ctx.snapshot.canCreateAdjustment=false;ctx.renderLines();assert(elements.saveBtn.disabled);assert(src.includes('if(snapshot.canCreateAdjustment!==true)'));assert(src.includes("$('addBtn').disabled=data.canCreateAdjustment!==true"));
console.log('PASS view-only cannot save');
