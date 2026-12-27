/* Shared, version-gated quantity selection. The server owns cost and bucket allocation. */
(()=>{
'use strict';
const scale=1e6;
function units(value){
 const q=Number(value),s=Math.round(q*scale);
 if(!['string','number'].includes(typeof value)||String(value).trim()===''||!Number.isFinite(q)||q<0||!Number.isSafeInteger(s)||Math.abs(q*scale-s)>1e-5)
  throw Error('Enter a valid quantity (up to six decimal places).');
 return s;
}
function validDate(value){
 if(value==='unknown')return true;
 if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(value))return false;
 const date=new Date(value+'T00:00:00Z');
 return Number.isFinite(+date)&&date.toISOString().slice(0,10)===value;
}
function parse(data){
 if(!data||typeof data!=='object'||Array.isArray(data))throw Error('Unified stock balances unavailable.');
 const out=new Map();
 for(const [code,plan] of Object.entries(data)){
  if(+plan?.inventoryCostVersion!==2||!Array.isArray(plan.lots))throw Error('Unified stock balances unavailable. Refresh the source.');
  const qty=units(plan.quantity),seen=new Set();
  let sum=0;
  for(const lot of plan.lots){
   const q=units(lot.qty);
   if(!q||!validDate(lot.expiryDate)||seen.has(lot.expiryDate))throw Error('Invalid source expiry balance for '+code+'.');
   seen.add(lot.expiryDate);sum+=q;
  }
  if(!qty||qty!==sum)throw Error('Source expiry quantities do not reconcile for '+code+'.');
  out.set(code,{qty,lots:plan.lots.map(lot=>({expiryDate:lot.expiryDate,qty:units(lot.qty)}))});
 }
 return out;
}
function create({version,movement,damageSource,scope,load,readyVersion,day}){
 let loaded=null,pending=null,epoch=0;
 const active=()=>+version()===2&&(
  ['BATCH_STOCK','STAFF_ALLOWANCE','BACK_SALE'].includes(movement())||
  (movement()==='STOCK_DAMAGE'&&damageSource()==='WAREHOUSE'));
 const key=()=>active()?movement()+'|'+scope():'';
 function current(){return loaded&&loaded.key===key()?loaded:null}
 async function prepare(){
  await readyVersion();
  if(!active())return false;
  const src=scope(),id=key();
  if(!/^[WB]:.+$/.test(src))throw Error('Select the stock source first.');
  if(current())return true;
  if(pending?.key===id)return pending.promise;
  // Each load gets a generation; changes and refreshes invalidate stale responses.
  const generation=++epoch;
  const promise=(async()=>{
   const map=parse(await load(src));
   if(generation!==epoch||key()!==id)throw Error('Stock source changed. Open the product picker again.');
   loaded={key:id,map,token:Object.freeze({generation,id})};
   return true;
  })();
  pending={key:id,promise};
  try{return await promise}finally{if(pending?.promise===promise)pending=null}
 }
 function token(){return current()?.token||null}
 function eligible(snapshot,code){
  const plan=snapshot?.map.get(String(code));if(!plan)return 0;
  if(!['BATCH_STOCK','BACK_SALE'].includes(movement()))return plan.qty;
  const date=day();if(!validDate(date)||date==='unknown')throw Error('Business date unavailable.');
  return plan.lots.reduce((sum,lot)=>sum+(lot.expiryDate==='unknown'||lot.expiryDate>=date?lot.qty:0),0);
 }
 function available(code){return eligible(current(),code)/scale}
 function read(code,value,expected=token()){
  const snapshot=current();
  if(!snapshot||!expected||expected!==snapshot.token)throw Error('Stock source changed or is not loaded. Refresh and select the product again.');
  const q=units(value),balance=eligible(snapshot,code);
  if(q<=0)throw Error('Quantity must be greater than zero.');
  if(q>balance)throw Error('Quantity exceeds available stock: '+balance/scale+'.');
  return {qty:q/scale,available:balance/scale};
 }
 function clear(){epoch++;loaded=null;pending=null}
 return Object.freeze({active,prepare,token,available,read,clear});
}
window.BBStockQuantityPicker=Object.freeze({create});
})();
