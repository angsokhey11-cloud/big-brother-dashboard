// Validate a planned physical stock move against its current canonical lots.
// A prefill does not reserve stock; final save remains the atomic authority.
(()=>{'use strict';
const scaled=value=>{
 const n=Number(value),s=Math.round(n*1e6);
 if(!Number.isFinite(n)||n<=0||!Number.isSafeInteger(s)||Math.abs(n*1e6-s)>1e-5)throw Error('Invalid planned quantity.');
 return s;
};
async function check(record,scope,mode,day,products){
 const api=window.BBInventoryV2;
 if(!api)throw Error('Stock Flow is not ready. Refresh the form.');
 if(!await api.ready())return null;
 if(record.expirySource!==scope||!/^([WB]):.+$/.test(scope))throw Error('Saved expiry source changed. Review the report in the planner before importing.');
 if(!Array.isArray(record.items)||!record.items.length)throw Error('Saved report has no products.');
 api.clear();
 const plan=await api.plan(scope),seen=new Set();
 return record.items.map(x=>{
  const code=String(x.code||x.productCode||''),p=products.find(p=>String(p.productCode)===code),balance=plan?.[code];
  if(!p||seen.has(code)||+balance?.inventoryCostVersion!==2||!Array.isArray(balance.lots))
   throw Error('Source stock changed for '+code+'. Review the saved report before importing.');
  seen.add(code);
  const qty=scaled(x.qty);
  if(!Array.isArray(x.expiryParts)||!x.expiryParts.length||qty!==x.expiryParts.reduce((n,part)=>n+scaled(part.qty),0))
   throw Error('Review the saved expiry quantities for '+code+'.');
  if(x.expiryParts.some(p=>p.expiryDate!=='unknown'&&(!/^\d{4}-\d{2}-\d{2}$/.test(p.expiryDate)||!Number.isFinite(Date.parse(p.expiryDate+'T00:00:00Z'))||new Date(p.expiryDate+'T00:00:00Z').toISOString().slice(0,10)!==p.expiryDate)))throw Error('Invalid expiry date for '+code+'.');
  const err=window.BBLots.validate(balance.lots,x.expiryParts,qty/1e6,mode,day);
  if(err)throw Error(code+' · '+err+'. Review the report before importing.');
  return {productCode:code,productName:p.productName,unit:p.unit,qty:qty/1e6,unitCost:0,
   availableBefore:Number(balance.quantity),expiryParts:x.expiryParts.map(part=>({...part})),expirySource:scope};
 });
}
const canonical=x=>JSON.stringify(x,(_,v)=>v&&typeof v==='object'&&!Array.isArray(v)?Object.fromEntries(Object.keys(v).sort().map(k=>[k,v[k]])):v);
function assertClaim(preview,claimed){
 if(!claimed||canonical(preview)!==canonical(claimed))throw Error('The report changed during import. Stock was not moved; recover the latest report from planner history.');
}
window.BBUnifiedPrefill=Object.freeze({check,assertClaim});
})();
