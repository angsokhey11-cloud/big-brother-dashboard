/* Optional Stock Allocation prefill. Does not submit or modify stock save process. */
(function(){
const bbPrefillOrder=import('../big-brother-products-editor/company-product-order.js?v=20261221-order1').then(()=>window.BBProductOrder.ready()).catch(()=>null);

'use strict';
const URL='https://sjfhlaclgmkwwofzstok.supabase.co',KEY='sb_publishable_w762jR65CWwlO30fKQsYOw_6L9grx8S';
const byId=id=>document.getElementById(id);
let saved=[];
let importing=false;
function validDate(value){
 const text=String(value||'');
 if(!/^\d{4}-\d{2}-\d{2}$/.test(text))return '';
 const d=new Date(text+'T00:00:00Z');
 return !isNaN(d)&&d.toISOString().slice(0,10)===text?text:'';
}
function plannedDate(payload){return validDate(payload.fields?.date)||validDate(payload.transactionDate)}
function allocationDate(payload,createdAt){
 const explicit=plannedDate(payload);
 if(explicit)return explicit;
 // Legacy records contain only creation time. Suggest its Cambodia calendar
 // date, clearly labelled as unconfirmed; never silently substitute today's date.
 const d=new Date(payload.created||createdAt||Date.now());
 const parts=new Intl.DateTimeFormat('en-GB',{timeZone:'Asia/Phnom_Penh',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(isNaN(d)?new Date():d);
 const get=type=>parts.find(p=>p.type===type).value;
 return get('year')+'-'+get('month')+'-'+get('day');
}
function applyAllocationDate(date){
 const original=byId('activityDate');
 if(!original)throw Error('Transaction date field is not ready.');
 original.value=date;
 original.dispatchEvent(new Event('change',{bubbles:true}));
 const dedicated=byId('bbBatchTransactionDate');if(dedicated)dedicated.value=date;
 // A previous trip's custom selling dates must never leak into a new batch.
 for(const id of ['bbBatchSellingFrom','bbBatchSellingTo']){
   const input=byId(id);if(input)input.value=date;
 }
 byId('bbBatchSellingTo')?.dispatchEvent(new Event('change',{bubbles:true}));
}

async function request(action,extra={}){let session=JSON.parse(localStorage.getItem('BB_SUPABASE_DEV_SESSION_V1')||'null');if(!session?.access_token)throw Error('Please sign in again.');if(session.expires_at&&session.expires_at<Date.now()/1000+45){const rr=await fetch(URL+'/auth/v1/token?grant_type=refresh_token',{method:'POST',headers:{apikey:KEY,'Content-Type':'application/json'},body:JSON.stringify({refresh_token:session.refresh_token})});if(!rr.ok)throw Error('Login expired.');session=await rr.json();session.expires_at=Math.floor(Date.now()/1000)+session.expires_in;localStorage.setItem('BB_SUPABASE_DEV_SESSION_V1',JSON.stringify(session))}
const res=await fetch(URL+'/functions/v1/bb-stock-allocation-prefill',{method:'POST',headers:{apikey:KEY,Authorization:'Bearer '+session.access_token,'Content-Type':'application/json'},body:JSON.stringify({action,...extra})});const data=await res.json();if(!res.ok||!data.success)throw Error(data.message||'Could not load allocations');return data}
function init(){const box=byId('newBatchFields');if(!box){setTimeout(init,300);return}if(byId('allocationPrefill'))return;const panel=document.createElement('div');panel.id='allocationPrefill';panel.style.cssText='margin:14px 0;padding:14px;border:1px solid #b8d2e9;background:#f0f7ff;border-radius:12px';panel.innerHTML='<label style="display:block;margin-bottom:7px;font-weight:700">📋 Load Saved Stock Allocation (Optional)</label><div style="display:flex;flex-wrap:wrap;gap:8px"><select id="allocationPrefillSelect" style="min-width:230px;flex:1"><option value="">Refresh to see saved allocations</option></select><button id="allocationPrefillRefresh" type="button">↻ Refresh</button><button id="allocationPrefillLoad" type="button">Load into Form</button></div><small id="allocationPrefillStatus" style="display:block;margin-top:7px">Only fills this form. You can edit everything before the normal Save.</small>';box.appendChild(panel);
const status=t=>byId('allocationPrefillStatus').textContent=t;
async function refreshAllocations(silent=false){const previous=saved[Number(byId('allocationPrefillSelect').value)]?.allocation_id;if(!silent)status('Loading saved allocations…');try{saved=(await request('list')).allocations||[];const sel=byId('allocationPrefillSelect');sel.replaceChildren(new Option('Select saved allocation',''));saved.forEach((r,i)=>{const p=r.payload||{},date=allocationDate(p,r.created_at);sel.add(new Option((p.locationName||r.location_code)+' · '+date+(plannedDate(p)?' (Planned)':' (Created; verify date)')+' · '+(p.salesmanName||''),String(i)))});if(previous){const next=saved.findIndex(x=>x.allocation_id===previous);if(next>=0)sel.value=String(next)}if(!silent)status(saved.length+' saved allocation(s) available.')}catch(e){if(!silent)status('Load error: '+e.message)}}byId('allocationPrefillRefresh').onclick=()=>refreshAllocations(false);/* Manual Refresh only: remove 15-second allocation polling. */
byId('allocationPrefillLoad').onclick=async()=>{if(importing)return;const value=byId('allocationPrefillSelect').value;if(value==='')return status('Choose an allocation first.');const r=saved[Number(value)],p=r?.payload;if(!p)return status('Allocation not found. Refresh.');if(typeof setFlow!=='function'||typeof setMovementType!=='function')return status('Batch form is not ready yet.');const missingProducts=(p.items||[]).filter(x=>!products.some(y=>String(y.productCode)===String(x.code)));if(missingProducts.length)return status('Cannot consume allocation: missing product(s): '+missingProducts.map(x=>x.name||x.code).join(', '));const date=allocationDate(p,r.created_at),explicit=plannedDate(p);if(!confirm('Batch Transaction Date: '+date+(explicit?' (saved planned date)':' (legacy creation date; verify before saving stock)')+'\n\nLoad '+(p.locationName||r.location_code)+' into the current form? This allocation will be permanently removed from the shared database immediately and cannot be loaded again. Unsaved form entries will be replaced. Continue?'))return;const btn=byId('allocationPrefillLoad');btn.disabled=true;importing=true;status('Loading allocation and removing it from shared database…');try{await bbPrefillOrder;if(flow!=='OUTFLOW')setFlow('OUTFLOW');if(movementType!=='BATCH_STOCK')setMovementType('BATCH_STOCK');if(byId('bbBatchStockSource')?.value!=='WAREHOUSE')window.BBBatchStockSource?.setWarehouse?.();applyAllocationDate(date);const setIndex=(id,list,key,val)=>{const i=list.findIndex(x=>String(x[key])===String(val||''));byId(id).value=i>=0?String(i):''};setIndex('batchLocationSelect',locations,'locationCode',r.location_code);setIndex('salesmanSelect',salesmen,'staffId',p.fields?.salesman);setIndex('driverSelect',drivers,'staffId',p.fields?.driver1);setIndex('driver2Select',drivers,'staffId',p.fields?.driver2);
const missing=[];items=(p.items||[]).slice().sort((a,b)=>window.BBProductOrder?.compare(a,b)||0).map(x=>{const product=products.find(y=>String(y.productCode)===String(x.code));if(!product){missing.push(x.name||x.code);return null}const qty=Number(x.qty)||0,stock=stockFor(product.productCode),purchasedAvailable=Number(stock.warehousePurchased??stock.warehouseGood)||0,zeroAvailable=Number(stock.warehouseZeroCost)||0;return {productCode:product.productCode,expiryParts:x.expiryParts,expirySource:p.expirySource,productName:product.productName,unit:product.unit,qty,unitCost:0,purchasedQty:qty,zeroCostQty:0,purchasedAvailableBefore:purchasedAvailable,zeroCostAvailableBefore:zeroAvailable,availableBefore:purchasedAvailable+zeroAvailable}}).filter(Boolean);window.renderItems();updatePreview();updateProductAvailability();await request('consume',{allocation_id:r.allocation_id});saved=saved.filter(x=>x.allocation_id!==r.allocation_id);byId('allocationPrefillSelect').replaceChildren(new Option('Refresh to see pending allocations',''));status((explicit?'Planned transaction date: ':'Legacy creation date suggested; verify transaction date: ')+date+'. Imported '+items.length+' products. Allocation removed from shared database; it cannot be loaded again. Purchased Out defaults to the imported Qty. Edit Purchased Out and Zero-Cost Out in the product list, then review stock availability before saving.'+(missing.length?' Missing products: '+missing.join(', '):''));}catch(e){status('Prefill not removed: '+e.message+'. Refresh and retry before saving stock.');}finally{importing=false;btn.disabled=false}};
// The one-use consume must finish before the normal stock save can run.
byId('saveBtn')?.addEventListener('click',event=>{if(importing){event.preventDefault();event.stopImmediatePropagation();status('Finishing allocation import. Please wait before saving stock.');}},true);
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init);else init();
})();