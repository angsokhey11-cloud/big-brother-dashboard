/* Version-gated Stock Flow payload contract, shared by desktop and mobile. */
(()=>{
'use strict';
const canonicalJson=value=>JSON.stringify(value,(_,v)=>v&&typeof v==='object'&&!Array.isArray(v)
 ?Object.fromEntries(Object.keys(v).sort().map(k=>[k,v[k]])):v);
const payloadIdentity=d=>{const copy={...d};delete copy.requestId;return canonicalJson(copy)};
const serverSplit=d=>['BATCH_STOCK','BATCH_TRANSFER','BACK_SALE','STAFF_ALLOWANCE'].includes(d.movementType)||
 (d.movementType==='STOCK_DAMAGE'&&d.damageSource==='WAREHOUSE');
function expiryPayload(d,{version,rows,readParts}){
 const unified=()=>Number(version)===2;
 const loanType=t=>['CUSTOMER_BORROW','CUSTOMER_BORROW_CLEAR'].includes(t);
 const usesExpiry=t=>t!=='PURCHASE'&&(!loanType(t)||unified());
 if(usesExpiry(d.movementType)){
  if(unified()&&d.items.length!==rows.length)throw Error('Product selection changed. Review before saving.');
  for(const [i,x] of d.items.entries()){
   if(x.productCode!==rows[i]?.productCode)throw Error('Product selection changed. Review before saving.');
   x.expiryParts=readParts(rows[i],x.qty);
   if(unified()){
    const validDate=v=>{
     if(v==='unknown')return true;
     if(typeof v!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(v))return false;
     const t=new Date(v+'T00:00:00Z');return Number.isFinite(+t)&&t.toISOString().slice(0,10)===v;
    };
    const scaled=q=>Number.isFinite(q)&&q>0&&Number.isSafeInteger(Math.round(q*1e6))&&Math.abs(q*1e6-Math.round(q*1e6))<1e-5;
    if(!scaled(x.qty)||!Array.isArray(x.expiryParts)||!x.expiryParts.length||
       x.expiryParts.some(p=>!validDate(p.expiryDate)||!scaled(p.qty))||
       x.expiryParts.reduce((n,p)=>n+Math.round(p.qty*1e6),0)!==Math.round(x.qty*1e6))
     throw Error('Review expiry quantities and dates for '+x.productCode+'.');
   }
   if(unified()&&loanType(d.movementType)){
    if(x.qty!==Math.round(x.qty*1e4)/1e4||x.expiryParts.some(p=>p.qty!==Math.round(p.qty*1e4)/1e4))
     throw Error('Stock Loan quantities allow up to four decimal places.');
    if(d.movementType==='CUSTOMER_BORROW'&&x.expiryParts.some(p=>p.expiryDate==='unknown'||!/^\d{4}-\d{2}-\d{2}$/.test(p.expiryDate)))
     throw Error('Enter the actual expiry date for each received Stock Loan quantity.');
   }
  }
 }
 if(['BATCH_STOCK','BACK_SALE'].includes(d.movementType))d.expiryPlanVersion=1;
 if(unified()){
  d.inventoryCostVersion=2;
  if(serverSplit(d))for(const x of d.items)for(const k of ['purchaseQty','purchasedQty','zeroCostQty','stockSource','costSource'])delete x[k];
 }
 return d;
}
window.BBStockFlowContract=Object.freeze({expiryPayload,payloadIdentity});
})();
