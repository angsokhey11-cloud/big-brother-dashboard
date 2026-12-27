import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
const context=vm.createContext({window:{}});
vm.runInContext(fs.readFileSync(new URL('../frontend/stock-flow-patches/stock-flow-contract.js',import.meta.url),'utf8'),context);
const {expiryPayload,payloadIdentity}=context.window.BBStockFlowContract;
const rows=[{productCode:'MILK',qty:5}];
const payload=(movementType='BATCH_STOCK')=>({movementType,stockSource:'OPEN_BATCH',sourceBatchId:'B1',batchId:'B2',customerId:'C1',borrowId:'LOAN1',note:'note',items:[{productCode:'MILK',qty:5,purchasedQty:3,zeroCostQty:2,costSource:'legacy',unitCost:2}]});
const parts=[{expiryDate:'2027-01-01',qty:2},{expiryDate:'2027-02-01',qty:3}];
const prep=(d,version=2,readParts=()=>parts)=>expiryPayload(d,{version,rows,readParts});
for(const t of ['BATCH_STOCK','BACK_SALE','STAFF_ALLOWANCE','STOCK_DAMAGE']){
 const d=prep({...payload(t),damageSource:'WAREHOUSE'});
 assert.equal(d.inventoryCostVersion,2);
 assert.equal(d.stockSource,'OPEN_BATCH');assert.equal(d.sourceBatchId,'B1');
 for(const k of ['purchasedQty','zeroCostQty','costSource'])assert.ok(!(k in d.items[0]));
 assert.deepEqual(d.items[0].expiryParts,parts);
}
for(const t of ['CUSTOMER_BORROW','CUSTOMER_BORROW_CLEAR','RECEIVE_FROM_CLIENT','DAMAGE_CLEAR','DAMAGE_EXCHANGE_RECEIVE']){
 const d=prep(payload(t));
 assert.equal(d.inventoryCostVersion,2);assert.deepEqual(d.items[0].expiryParts,parts);
 assert.equal(d.borrowId,'LOAN1');assert.equal(d.batchId,'B2');
}
assert.throws(()=>prep(payload('CUSTOMER_BORROW'),2,()=>[{expiryDate:'unknown',qty:5}]),/actual expiry/);
assert.doesNotThrow(()=>prep(payload('CUSTOMER_BORROW_CLEAR'),2,()=>[{expiryDate:'unknown',qty:5}]));
for(const bad of [[],[{expiryDate:'2027-02-30',qty:5}],[{expiryDate:'2027-01-01',qty:4}],[{expiryDate:'2027-01-01',qty:-1},{expiryDate:'2027-02-01',qty:6}],[{expiryDate:'2027-01-01',qty:NaN}]]){
 assert.throws(()=>prep(payload('CUSTOMER_BORROW_CLEAR'),2,()=>bad),/Review expiry/);
}
const fractional=payload('CUSTOMER_BORROW');fractional.items[0].qty=1.23456;
assert.throws(()=>prep(fractional,2,()=>[{expiryDate:'2027-01-01',qty:1.23456}]),/four decimal/);
const legacy=prep(payload('CUSTOMER_BORROW'),1,()=>{throw Error('legacy loan must not need a plan')});
assert.ok(!('inventoryCostVersion' in legacy));assert.ok(!('expiryParts' in legacy.items[0]));assert.equal(legacy.items[0].zeroCostQty,2);
const legacyBatch=prep(payload(),1);assert.equal(legacyBatch.items[0].zeroCostQty,2);assert.equal(legacyBatch.expiryPlanVersion,1);
const purchase=prep({...payload('PURCHASE'),items:[{purchaseItemId:'P1',productCode:'MILK',qty:5,purchasedQty:9,expiryDate:'2027-01-01',unitCost:4}]},2,()=>{throw Error('purchase uses its own expiry')});
assert.equal(purchase.items[0].purchasedQty,9);assert.equal(purchase.items[0].unitCost,4);assert.ok(!('expiryParts' in purchase.items[0]));
const d=prep(payload('CUSTOMER_BORROW_CLEAR'));const f=payloadIdentity(d);
assert.equal(payloadIdentity({...d,requestId:'retry-1'}),f);
assert.equal(payloadIdentity(Object.fromEntries(Object.entries(d).reverse())),f);
for(const changed of [{note:'other'},{batchId:'B3'},{borrowId:'LOAN2'},{customerId:'C2'},{items:[{...d.items[0],expiryParts:[{expiryDate:'2027-01-01',qty:5}]}]}])assert.notEqual(payloadIdentity({...d,...changed}),f);
assert.throws(()=>prep({...payload(),items:[{productCode:'OTHER',qty:5}]}),/selection changed/);
console.log('Stock Flow V2 payload, request fingerprint and legacy compatibility tests passed');
