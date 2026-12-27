/* BIG BROTHER — Batch V2 Live / Closed Report */
(function(){
'use strict';
const SB_URL='https://sjfhlaclgmkwwofzstok.supabase.co';
const SB_KEY='sb_publishable_w762jR65CWwlO30fKQsYOw_6L9grx8S';
const SESSION_KEY='BB_SUPABASE_DEV_SESSION_V1';
const MODE=String(window.BB_BATCH_PAGE_MODE||'live').toLowerCase();
let session=null,lastRevision='',rows=[],selected='',editorSeq=0,detailSeq=0,loading=false;
let editData=null,editRows=[];
const $=id=>document.getElementById(id);
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#039;'}[c]));
const qty=v=>Number(v||0).toLocaleString(undefined,{maximumFractionDigits:3});
function bbShowDate(value){
 const raw=String(value??'').trim(),m=raw.match(/^(\d{4})-(\d{2})-(\d{2})(?=$|T|\s)/);
 if(!raw)return '—';
 const mons=['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
 if(m&&+m[2]>=1&&+m[2]<=12&&+m[3]>=1&&+m[3]<=31)return m[3]+'-'+mons[+m[2]-1]+'-'+m[1];
 const d=new Date(raw);
 return Number.isNaN(d.getTime())?raw:d.toLocaleDateString('en-GB',{day:'2-digit',month:'short',year:'numeric',timeZone:'Asia/Phnom_Penh'}).replace(/ /g,'-');
}
function readSession(){try{return JSON.parse(localStorage.getItem(SESSION_KEY)||'null')}catch(_){return null}}
function saveSession(s){session=s||null;try{if(!s)localStorage.removeItem(SESSION_KEY);else{if(!s.expires_at&&s.expires_in)s.expires_at=Math.floor(Date.now()/1000)+Number(s.expires_in);localStorage.setItem(SESSION_KEY,JSON.stringify(s))}}catch(_){}}
async function parse(r){const t=await r.text();let d={};try{d=t?JSON.parse(t):{}}catch(_){d={message:t}}if(!r.ok)throw new Error(d.message||d.error_description||d.error||('Request failed '+r.status));return d}
let refreshing;
function refreshSession(){
  if(!refreshing) refreshing=renewSession().finally(()=>{refreshing=null});
  return refreshing;
}
async function renewSession(){const s=readSession();if(!s?.refresh_token)throw new Error('Please sign in from the BIG BROTHER Dashboard.');const r=await fetch(SB_URL+'/auth/v1/token?grant_type=refresh_token',{method:'POST',headers:{apikey:SB_KEY,'Content-Type':'application/json'},body:JSON.stringify({refresh_token:s.refresh_token}),cache:'no-store'});saveSession(await parse(r));return session}
async function ensure(){session=readSession();if(!session?.access_token)throw new Error('Please sign in from the BIG BROTHER Dashboard.');if(session.expires_at&&Number(session.expires_at)<Math.floor(Date.now()/1000)+45)await refreshSession();return session}
async function rpc(fn,args={}){await ensure();let r=await fetch(SB_URL+'/rest/v1/rpc/'+fn,{method:'POST',headers:{apikey:SB_KEY,Authorization:'Bearer '+session.access_token,'Content-Type':'application/json'},body:JSON.stringify(args),cache:'no-store'});if(r.status===401){await refreshSession();r=await fetch(SB_URL+'/rest/v1/rpc/'+fn,{method:'POST',headers:{apikey:SB_KEY,Authorization:'Bearer '+session.access_token,'Content-Type':'application/json'},body:JSON.stringify(args),cache:'no-store'})}return parse(r)}
function badge(s){const x=String(s||'').toUpperCase();const c=x==='OPEN'?'open':x==='CLEARED'?'cleared':x==='CLOSED'?'closed':'muted';return `<span class="badge ${c}">${esc(x||'—')}</span>`}
function shell(){document.body.innerHTML=`<div class="page"><div class="top"><div><h1>${MODE==='closed'?'✅ Closed Batch':'🧾 Batch Report'}</h1><div class="sub">${MODE==='closed'?'Permanent completed Batch history':'Salesman batch stock · Sent / Sold / Back / Damage / Remaining'}</div></div><div class="top-actions"><span class="secure">🔐 SUPABASE LIVE</span><button id="refresh" class="btn ghost">↻ Refresh</button></div></div><div class="kpis" id="kpis"></div><div class="card"><div class="toolbar"><input id="search" placeholder="Search Batch / salesman / location"><select id="statusFilter">${MODE==='closed'?'<option value="CLOSED">Closed</option>':'<option value="">Open + Cleared</option><option value="OPEN">Open</option><option value="CLEARED">Cleared</option>'}</select><span id="sync" class="sync">Loading…</span></div><div class="tablewrap"><table><thead><tr><th>#</th><th>Batch</th><th>Date</th><th>Salesman</th><th>Location</th><th class="num">Sent</th><th class="num">Sold</th><th class="num">Back</th><th class="num">Damage</th><th class="num">Remaining</th><th>Status</th></tr></thead><tbody id="body"></tbody></table></div></div></div><div class="overlay" id="overlay"><div class="modal"><div class="modal-head"><div><h2 id="detailTitle">Batch</h2><div id="detailSub" class="sub"></div></div><button class="x" id="closeModal">×</button></div><div id="detailBody"></div></div></div>`;
$('refresh').onclick=()=>load(true);$('search').oninput=render;$('statusFilter').onchange=render;$('closeModal').onclick=()=>$('overlay').classList.remove('show');$('overlay').onclick=e=>{if(e.target===$('overlay'))$('overlay').classList.remove('show')};}
function render(){const q=$('search').value.trim().toLowerCase(),st=$('statusFilter').value;let list=rows.filter(x=>MODE==='closed'?String(x.status).toUpperCase()==='CLOSED':String(x.status).toUpperCase()!=='CLOSED');if(st)list=list.filter(x=>String(x.status).toUpperCase()===st);if(q)list=list.filter(x=>[x.batchId,x.salesmanName,x.locationCode,x.locationName].join(' ').toLowerCase().includes(q));$('body').innerHTML=list.length?list.map((x,n)=>`<tr data-id="${esc(x.batchId)}"><td>${n+1}</td><td><div class="phone">${esc(x.locationName)} · ${esc(bbShowDate(x.batchDate))}<br>${esc(x.salesmanName)}</div><strong>${esc(x.batchId)}</strong><div class="tiny">${x.invoiceCount||0} invoice(s) · ${x.lineCount||0} item(s)</div></td><td>${esc(bbShowDate(x.batchDate))}</td><td>${esc(x.salesmanName||'—')}</td><td>${esc(x.locationName||'—')}</td><td class="num">${qty(x.issuedQty)}</td><td class="num">${qty(x.soldQty)}</td><td class="num">${qty(x.backSaleQty)}</td><td class="num">${qty(x.damagedQty)}</td><td class="num remain">${qty(x.remainingQty)}</td><td>${badge(x.status)}</td></tr>`).join(''):`<tr><td colspan="11" class="empty">${MODE==='closed'?'No closed batches yet.':'No live batches yet.'}</td></tr>`;document.querySelectorAll('#body .num').forEach(td=>td.classList.toggle('zero',td.textContent===qty(0)));document.querySelectorAll('#body tr[data-id]').forEach(r=>r.onclick=()=>openDetail(r.dataset.id));const live=rows.filter(x=>String(x.status).toUpperCase()==='OPEN'),cleared=rows.filter(x=>String(x.status).toUpperCase()==='CLEARED'),closed=rows.filter(x=>String(x.status).toUpperCase()==='CLOSED');$('kpis').innerHTML=MODE==='closed'?`<div class="kpi"><span>Closed Batches</span><strong>${closed.length}</strong></div><div class="kpi"><span>Total Sold</span><strong>${qty(closed.reduce((a,x)=>a+Number(x.soldQty||0),0))}</strong></div><div class="kpi"><span>Total Back</span><strong>${qty(closed.reduce((a,x)=>a+Number(x.backSaleQty||0),0))}</strong></div><div class="kpi"><span>Total Damage</span><strong>${qty(closed.reduce((a,x)=>a+Number(x.damagedQty||0),0))}</strong></div>`:`<div class="kpi"><span>Open Batches</span><strong>${live.length}</strong></div><div class="kpi"><span>Cleared / Ready Close</span><strong>${cleared.length}</strong></div><div class="kpi"><span>Live Remaining</span><strong>${qty(live.reduce((a,x)=>a+Number(x.remainingQty||0),0))}</strong></div><div class="kpi"><span>Live Sold</span><strong>${qty(live.reduce((a,x)=>a+Number(x.soldQty||0),0))}</strong></div>`;}

function productRank(code){return window.BBProductOrder?.rank(code)??999999;}
function sortProducts(list){
  return (Array.isArray(list)?list:[]).slice().sort((a,b)=>{
    const ar=productRank(a.productCode),br=productRank(b.productCode);
    if(ar!==br)return ar-br;
    return String(a.productName||a.productCode||'').localeCompare(String(b.productName||b.productCode||''),undefined,{sensitivity:'base'});
  });
}
function ensureEditOverlay(){
  let overlay=$('batchEditOverlay');
  if(overlay)return overlay;
  overlay=document.createElement('div');
  overlay.id='batchEditOverlay';
  overlay.className='overlay batch-edit-overlay';
  overlay.innerHTML=
    '<div class="modal batch-edit-modal">'+
      '<div class="modal-head"><div><h2 id="batchEditTitle">Edit Batch</h2><div id="batchEditSub" class="sub"></div></div><button class="x" id="batchEditClose">×</button></div>'+
      '<div class="batch-edit-body">'+
        '<details open><summary>Batch Information</summary>'+
        '<div class="batch-edit-header-grid">'+
          '<div class="batch-edit-location"><label>Salesman *</label><select id="batchEditSalesman"><option value="">Loading Salesmen…</option></select></div>'+
          '<div class="batch-edit-location"><label>Driver 1 *</label><select id="batchEditDriver"><option value="">Loading Drivers…</option></select></div>'+
          '<div class="batch-edit-location"><label>Driver 2 (Optional)</label><select id="batchEditDriver2"><option value="">No Driver 2</option></select></div>'+
          '<div class="batch-edit-location"><label>Batch Location *</label><select id="batchEditLocation"><option value="">Loading Locations…</option></select></div>'+ 
          '<div class="batch-edit-location"><label>Batch Date *</label><input id="batchEditDate" type="date" required><div class="batch-edit-location-help">Changes Batch Date only; invoice and stock transaction dates stay unchanged.</div></div>'+
          '<div class="batch-edit-location"><label>Allowed Selling From</label><input id="batchEditSellingFrom" type="date"></div>'+
          '<div class="batch-edit-location"><label>Allowed Selling To</label><input id="batchEditSellingTo" type="date"></div>'+
        '</div>'+
        '<div id="batchEditLocationHelp" class="batch-edit-location-help batch-edit-header-help"></div>'+
        '</details><div class="batch-edit-reason"><label>Correction Reason *</label><textarea id="batchEditReason" placeholder="Example: Extend trip dates from 20-Nov to 22-Nov"></textarea></div>'+
        '<div id="batchEditSellingHelp" class="batch-edit-location-help" style="margin-top:9px"></div>'+
        '<div style="display:flex;align-items:center;flex-wrap:wrap;gap:10px;margin:9px 0 16px">'+
          '<button type="button" id="batchEditSaveSelling" class="btn ghost" hidden>Save Selling Date Range</button>'+
          '<span id="batchEditSellingStatus" role="status" class="batch-edit-location-help"></span>'+
        '</div>'+
        '<div class="batch-edit-warning">Enter adjustments only. <b>IN</b> from warehouse · <b>OUT</b> to warehouse. Used stock is protected.</div>'+'<div class="batch-edit-toolbar"><select id="batchEditAddProduct"><option value="">Add New Product…</option></select><button type="button" id="batchEditAddBtn" class="btn ghost">＋ Add</button></div>'+

        '<div class="tablewrap batch-edit-tablewrap"><table class="batch-edit-table"><thead id="adjustHead"></thead><tbody id="batchEditRows"></tbody></table></div>'+
        '<div id="batchEditStatus" class="batch-edit-status"></div>'+
      '</div>'+
      '<div class="batch-edit-actions"><button type="button" id="batchEditCancel" class="btn ghost">Cancel</button><button type="button" id="batchEditSave" class="btn primary">Save Changes</button></div>'+
    '</div>';
  document.body.appendChild(overlay);
  $('batchEditClose').onclick=closeBatchEditor;
  $('batchEditCancel').onclick=closeBatchEditor;
  overlay.onclick=e=>{if(e.target===overlay)closeBatchEditor()};
  $('batchEditAddBtn').onclick=addBatchEditProduct;
  $('batchEditSave').onclick=saveBatchEdit;
  $('batchEditSaveSelling').onclick=saveBatchSellingDateRange;
  function bindEditHost(host){
    if(!host)return;
    host.addEventListener('input',event=>{
      const input=event.target.closest('[data-edit-code]');
      if(!input)return;
      const row=editRows.find(x=>x.productCode===input.dataset.editCode);
      if(!row)return;
      if(!['inZero','inPurchased','outZero','outPurchased'].includes(input.dataset.editField))return;
      row[input.dataset.editField]=input.value===''?0:Number(input.value);
      recalculateBatchEditRow(row);
      for(const target of host.querySelectorAll('[data-edit-preview]')){
        if(target.dataset.editPreview===row.productCode)target.textContent=batchEditPreview(row);
      }
    });
    host.addEventListener('click',event=>{
      const btn=event.target.closest('[data-edit-remove]');
      if(!btn)return;
      const row=editRows.find(x=>x.productCode===btn.dataset.editRemove);
      if(!row)return;
      if(!row.canRemove){
        $('batchEditStatus').textContent='This product already has used stock and cannot be removed.';
        $('batchEditStatus').className='batch-edit-status error';
        return;
      }
      editRows=editRows.filter(x=>x.productCode!==row.productCode);
      renderBatchEditor();
    });
  }
  bindEditHost($('batchEditRows'));

  return overlay;
}
function closeBatchEditor(){
  ++editorSeq;
  const overlay=$('batchEditOverlay');
  if(overlay)overlay.classList.remove('show');
}
function rowProduct(code){
  return (editData&&Array.isArray(editData.products)?editData.products:[]).find(x=>String(x.productCode)===String(code))||null;
}
function recalculateBatchEditRow(row){
  // Preserve ISSUED totals for the existing correction RPC and already-used
  // protection. These are accounting baselines, not the live UI balances.
  const baseP=Number(row.basePurchasedQty||0),baseZ=Number(row.baseZeroCostQty||0);
  const deltaP=Number(row.inPurchased||0)-Number(row.outPurchased||0);
  const deltaZ=Number(row.inZero||0)-Number(row.outZero||0);
  row.purchasedQty=Number((baseP+deltaP).toFixed(4));
  row.zeroCostQty=Number((baseZ+deltaZ).toFixed(4));
  // Preview must use CURRENT UNSOLD / UNRETURNED batch stock by source.
  // The existing server RPC already returns purchasedRemainingQty and
  // zeroCostRemainingQty from the batch's current stock snapshots.
  row.afterAvailablePurchasedQty=Number((Number(row.availablePurchasedQty||0)+deltaP).toFixed(4));
  row.afterAvailableZeroCostQty=Number((Number(row.availableZeroCostQty||0)+deltaZ).toFixed(4));
}
function batchEditPreview(row){
  const purchased=Number(row.availablePurchasedQty||0);
  const zero=Number(row.availableZeroCostQty||0);
  const used=Number(row.consumedQty||0);
  if(!zero&&!row.inZero&&!row.outZero) return 'Available '+qty(purchased)+(used?' · Used '+qty(used):'')+
    (row.inPurchased||row.outPurchased?' → '+qty(row.afterAvailablePurchasedQty):'');
  let message=(used?'Used '+qty(used)+' · ':'')+'Available Now: Total '+qty(purchased+zero)+
    ' · Purchased '+qty(purchased)+' · Zero-Cost '+qty(zero);
  const hasAdjustment=['inPurchased','outPurchased','inZero','outZero']
    .some(field=>Number(row[field]||0)>0);
  if(hasAdjustment){
    const afterP=Number(row.afterAvailablePurchasedQty||0);
    const afterZ=Number(row.afterAvailableZeroCostQty||0);
    message+='  →  After Adjustment: Total '+qty(afterP+afterZ)+
      ' · Purchased '+qty(afterP)+' · Zero-Cost '+qty(afterZ);
  }
  return message;
}
function adjustmentInput(row,field,name,kind){
  const n=Number(row[field]||0);
  return '<input class="batch-edit-qty batch-edit-adjust-'+kind+'" type="number" inputmode="decimal" min="0" step="0.0001" placeholder="0"'+
    ' aria-label="'+esc(name+' for '+(row.productName||row.productCode))+'"'+
    ' data-edit-code="'+esc(row.productCode)+'" data-edit-field="'+field+'"'+
    ' value="'+(n>0?String(n):'')+'">';
}
function renderBatchEditor(){
  const body=$('batchEditRows');
  if(!body||!editData)return;
  editRows.sort((a,b)=>{
    const ar=productRank(a.productCode),br=productRank(b.productCode);
    return ar-br||String(a.productName||a.productCode).localeCompare(String(b.productName||b.productCode));
  });
  const hasIn=r=>Number(rowProduct(r.productCode)?.warehouseZeroCostQty)>0;
  const hasOut=r=>r.availableZeroCostQty>0;
  const zin=editRows.some(hasIn),zout=editRows.some(hasOut);
  $('adjustHead').innerHTML='<tr><th>#</th><th>Product</th>'+
    (zin?'<th>IN<br>Zero-cost</th>':'')+'<th>IN<br>Purchased</th>'+
    (zout?'<th>OUT<br>Zero-cost</th>':'')+'<th>OUT<br>Purchased</th><th class="used">Used</th><th aria-label="Remove"></th></tr>';
  body.innerHTML=editRows.length?editRows.map((row,i)=>{
    return '<tr>'+
      '<td class="batch-edit-index">'+(i+1)+'</td>'+
      '<td class="batch-edit-product"><strong>'+esc(row.productName||row.productCode)+'</strong>'+
        '<div class="tiny batch-edit-preview" data-edit-preview="'+esc(row.productCode)+'">'+batchEditPreview(row)+'</div></td>'+
      (zin?(hasIn(row)?'<td class="num batch-edit-in">'+adjustmentInput(row,'inZero','Adjustment IN Zero-Cost','in')+'</td>':'<td>—</td>'):'')+
      '<td class="num batch-edit-in">'+adjustmentInput(row,'inPurchased','Adjustment IN Purchased','in')+'</td>'+
      (zout?(hasOut(row)?'<td class="num batch-edit-out">'+adjustmentInput(row,'outZero','Adjustment OUT Zero-Cost','out')+'</td>':'<td>—</td>'):'')+
      '<td class="num batch-edit-out">'+adjustmentInput(row,'outPurchased','Adjustment OUT Purchased','out')+'</td>'+
      '<td class="num used">'+qty(row.consumedQty)+'</td>'+
      '<td><button type="button" class="batch-edit-remove" data-edit-remove="'+esc(row.productCode)+'" '+(row.canRemove?'':'disabled')+' title="Remove unused product from Batch">×</button></td>'+
    '</tr>';
  }).join(''):'<tr><td colspan="8" class="empty">Add at least one Product.</td></tr>';

  const existing=new Set(editRows.map(x=>x.productCode));
  const choices=sortProducts(editData.products).filter(x=>
    !existing.has(x.productCode) &&
    (Number(x.warehousePurchasedQty||0)>0.000001 || Number(x.warehouseZeroCostQty||0)>0.000001)
  );
  $('batchEditAddProduct').innerHTML='<option value="">Add New Product…</option>'+
    choices.map(p=>'<option value="'+esc(p.productCode)+'">'+esc(p.productName)+'</option>').join('');
}
function addBatchEditProduct(){
  const select=$('batchEditAddProduct');
  const code=String(select&&select.value||'').trim();
  if(!code)return;
  const p=rowProduct(code);
  if(!p)return;
  editRows.push({productCode:p.productCode,productName:p.productName,unit:p.unit||'',basePurchasedQty:0,baseZeroCostQty:0,availablePurchasedQty:0,availableZeroCostQty:0,afterAvailablePurchasedQty:0,afterAvailableZeroCostQty:0,purchasedQty:0,zeroCostQty:0,inPurchased:0,inZero:0,outPurchased:0,outZero:0,minimumPurchasedQty:0,minimumZeroCostQty:0,consumedQty:0,canRemove:true});
  select.value='';
  renderBatchEditor();
  const target=document.querySelector('[data-edit-code="'+code.replace(/"/g,'\\"')+'"]');
  if(target){try{target.focus();target.select()}catch(_){}}
}
function normalizedBatchEditItems(rows){
  return (Array.isArray(rows)?rows:[]).map(row=>({
    productCode:String(row.productCode||'').trim(),
    purchasedQty:Math.max(0,Number(row.purchasedQty!=null?row.purchasedQty:row.purchasedIssuedQty||0)),
    zeroCostQty:Math.max(0,Number(row.zeroCostQty!=null?row.zeroCostQty:row.zeroCostIssuedQty||0))
  })).filter(row=>row.productCode&&row.purchasedQty+row.zeroCostQty>0.000001).sort((a,b)=>productRank(a.productCode)-productRank(b.productCode)||a.productCode.localeCompare(b.productCode));
}
function batchEditItemsChanged(items){
  const before=normalizedBatchEditItems(editData&&editData.items||[]);
  const after=normalizedBatchEditItems(items);
  return JSON.stringify(before)!==JSON.stringify(after);
}
async function openBatchEditor(id){
  const overlay=ensureEditOverlay();
  if(overlay.classList.contains('show')) return;
  const ticket=++editorSeq;
  overlay.classList.add('waiting');
  $('batchEditTitle').textContent='Edit '+id;
  $('batchEditSub').textContent='';
  overlay.querySelector('.modal').scrollTop=0;
  $('batchEditStatus').textContent='Loading Batch…';
  $('batchEditStatus').className='batch-edit-status';
  $('batchEditSave').disabled=true;
  overlay.classList.add('show');
  try{
    const results=await Promise.all([
      rpc('bb_stock_batch_edit_options',{p_batch_id:id}),
      rpc('bb_stock_batch_edit_header_options',{p_batch_id:id}),
      rpc('bb_is_admin').catch(()=>false)
    ]);
    if(ticket!==editorSeq)return;
    const data=results[0],headerData=results[1]||{};
    const isAdmin=results[2]===true;
    editData=data;
    editData.headerEdit=headerData;
    editRows=(data.items||[]).map(x=>({
      productCode:x.productCode,productName:x.productName,unit:x.unit||'',
      // Keep original issued totals for saving; use live remaining quantities for display.
      basePurchasedQty:Number(x.purchasedIssuedQty||0),
      baseZeroCostQty:Number(x.zeroCostIssuedQty||0),
      availablePurchasedQty:Number(x.purchasedRemainingQty||0),
      availableZeroCostQty:Number(x.zeroCostRemainingQty||0),
      afterAvailablePurchasedQty:Number(x.purchasedRemainingQty||0),
      afterAvailableZeroCostQty:Number(x.zeroCostRemainingQty||0),
      purchasedQty:Number(x.purchasedIssuedQty||0),
      zeroCostQty:Number(x.zeroCostIssuedQty||0),
      inPurchased:0,inZero:0,outPurchased:0,outZero:0,
      minimumPurchasedQty:Number(x.minimumPurchasedQty||0),
      minimumZeroCostQty:Number(x.minimumZeroCostQty||0),
      consumedQty:Number(x.consumedQty||0),canRemove:x.canRemove===true
    }));
    $('batchEditTitle').textContent='Edit '+(data.batch&&data.batch.batchId||id);
    $('batchEditSub').textContent=[bbShowDate(data.batch&&data.batch.batchDate),data.batch&&data.batch.salesmanName,data.batch&&(data.batch.locationName||''),data.batch&&data.batch.status].filter(Boolean).join(' · ');
    const canHeader=headerData.canEditHeader===true;
    const locationSelect=$('batchEditLocation');
    const salesmanSelect=$('batchEditSalesman');
    const driverSelect=$('batchEditDriver');
    const driver2Select=$('batchEditDriver2');
    const locations=Array.isArray(headerData.locations)?headerData.locations:[];
    const salesmen=Array.isArray(headerData.salesmen)?headerData.salesmen:[];
    const drivers=Array.isArray(headerData.drivers)?headerData.drivers:[];
    locationSelect.innerHTML=locations.map(x=>'<option value="'+esc(x.locationCode)+'">'+esc(x.locationName||'—')+'</option>').join('');
    salesmanSelect.innerHTML=salesmen.map(x=>'<option value="'+esc(x.staffId)+'">'+esc(x.staffName)+'</option>').join('');
    driverSelect.innerHTML=drivers.map(x=>'<option value="'+esc(x.staffId)+'">'+esc(x.staffName)+'</option>').join('');
    driver2Select.innerHTML='<option value="">No Driver 2</option>'+drivers.map(x=>'<option value="'+esc(x.staffId)+'">'+esc(x.staffName)+'</option>').join('');
    // A batch can retain a driver whose current staff role has since changed.
    // Always display the saved assignment, even when it is absent from the
    // list of active Driver staff. This never changes or saves batch data.
    function includeSavedDriver(select,id,name){
      const savedId=String(id||'').trim();
      if(!savedId || Array.from(select.options).some(option=>option.value===savedId))return;
      const option=document.createElement('option');
      option.value=savedId;
      option.textContent=String(name||savedId)+' (current assignment)';
      select.appendChild(option);
    }
    includeSavedDriver(driverSelect,headerData.driverStaffId,headerData.driverName);
    includeSavedDriver(driver2Select,headerData.driver2StaffId,headerData.driver2Name);
    locationSelect.value=String(headerData.locationCode||data.batch&&data.batch.locationCode||'');
    salesmanSelect.value=String(headerData.salesmanStaffId||'');
    driverSelect.value=String(headerData.driverStaffId||'');
    driver2Select.value=String(headerData.driver2StaffId||'');
    $('batchEditDate').value=String(data.batch&&data.batch.batchDate||'').slice(0,10);
    [locationSelect,salesmanSelect,driverSelect,driver2Select].forEach(el=>el.disabled=!canHeader);
    $('batchEditDate').disabled=headerData.canEditRouting!==true;
    $('batchEditDate').title=$('batchEditDate').disabled?'Date is locked after Invoice or stock usage.':'';
    const hasWindow=data.batch&&Object.prototype.hasOwnProperty.call(data.batch,'sellingDateFrom')&&
      Object.prototype.hasOwnProperty.call(data.batch,'sellingDateTo');
    const windowOpen=String(data.batch&&data.batch.status||'').toUpperCase()==='OPEN';
    const canEditWindow=isAdmin&&windowOpen&&hasWindow;
    $('batchEditSellingFrom').value=String(data.batch&&data.batch.sellingDateFrom||'').slice(0,10);
    $('batchEditSellingTo').value=String(data.batch&&data.batch.sellingDateTo||'').slice(0,10);
    $('batchEditSellingFrom').disabled=!canEditWindow;
    $('batchEditSellingTo').disabled=!canEditWindow;
    $('batchEditSaveSelling').hidden=!isAdmin;
    $('batchEditSaveSelling').disabled=!canEditWindow;
    $('batchEditSellingStatus').textContent='';
    $('batchEditSellingHelp').textContent=!hasWindow
      ? 'Selling date range is not available in this database yet. Apply the Batch Editor selling-window SQL migration.'
      : !windowOpen
        ? 'Only an OPEN Batch selling range can be edited. Closed or cleared batches are protected.'
        : !isAdmin
          ? 'Admin-only setting. Staff selling dates must stay inside this range.'
          : 'Admin may adjust the selling window even after invoices exist. Saved invoice dates must remain inside the new range. For a date-only correction, enter a reason and press Save Changes below (or Save Selling Date Range here).';
    $('batchEditLocationHelp').textContent=canHeader
      ? 'Safe to correct routing now — this Batch has no Invoice / used stock yet.'
      : ((headerData.blockReason||'Batch Salesman / Driver / Location are locked because this Batch already has activity.')+' Product quantities below can still be corrected.');
    $('batchEditLocationHelp').className='batch-edit-location-help batch-edit-header-help '+(canHeader?'ok':'locked');
    $('batchEditReason').value='';
    $('batchEditStatus').textContent='';
    $('batchEditSave').disabled=false;
    renderBatchEditor();
    overlay.classList.remove('waiting');
    overlay.querySelector('.batch-edit-tablewrap').scrollTo(0,0);
    overlay.querySelector('details').open=!matchMedia('(max-width:760px)').matches;
  }catch(e){
    if(ticket!==editorSeq)return;
    $('batchEditStatus').textContent=e.message||String(e);
    $('batchEditStatus').className='batch-edit-status error';
  }
}

async function saveBatchSellingDateRange(){
  if(!editData?.batch?.batchId)return false;
  const status=$('batchEditSellingStatus'),button=$('batchEditSaveSelling');
  const main=$('batchEditStatus'),mainButton=$('batchEditSave');
  const fail=message=>{
    status.textContent=message;
    status.style.color='#b94141';
    main.textContent='❌ '+message;
    main.className='batch-edit-status error';
  };
  const id=editData.batch.batchId;
  const from=String($('batchEditSellingFrom').value||'').trim();
  const to=String($('batchEditSellingTo').value||'').trim();
  const oldFrom=String(editData.batch.sellingDateFrom||'').slice(0,10);
  const oldTo=String(editData.batch.sellingDateTo||'').slice(0,10);
  const reason=String($('batchEditReason').value||'').trim();
  if(!/^\d{4}-\d{2}-\d{2}$/.test(from)||!/^\d{4}-\d{2}-\d{2}$/.test(to)||from>to){
    fail('Select a valid Allowed From and To date (From cannot be after To).');return false;
  }
  if(from===oldFrom&&to===oldTo){fail('Selling date range has not changed.');return false;}
  if(reason.length<5){fail('Enter a correction reason of at least 5 characters.');$('batchEditReason').focus();return false;}
  if(!confirm('Update allowed selling dates for '+id+'?\n'+
    (oldFrom?bbShowDate(oldFrom)+' → '+bbShowDate(oldTo):'Not configured')+
    '  ⇒  '+bbShowDate(from)+' → '+bbShowDate(to)+
    '\n\nAlready saved invoice dates and Batch Date will NOT be changed.'))return false;
  button.disabled=true;button.textContent='Saving Selling Dates…';
  mainButton.disabled=true;
  status.style.color='';status.textContent='';
  main.textContent='Saving selling date range…';
  main.className='batch-edit-status';
  try{
    const fresh=await rpc('bb_stock_batch_edit_options',{p_batch_id:id});
    if(String(fresh.batch?.sellingDateFrom||'').slice(0,10)!==oldFrom||
       String(fresh.batch?.sellingDateTo||'').slice(0,10)!==oldTo)
      throw Error('Another user changed this selling range. Reopen Batch Editor and review the latest dates.');
    const saved=await rpc('bb_stock_admin_update_selling_window_v1',{
      p_batch_id:id,p_from:from,p_to:to,p_reason:reason
    });
    if(saved?.success!==true)throw Error('Selling date range was not confirmed by the database.');
    editData.batch.sellingDateFrom=from;
    editData.batch.sellingDateTo=to;
    status.style.color='#16855c';
    status.textContent='Saved · '+bbShowDate(from)+' → '+bbShowDate(to)+'. Invoice Generator uses this Batch restriction.';
    main.textContent='✅ Selling dates saved: '+bbShowDate(from)+' → '+bbShowDate(to)+'.';
    main.className='batch-edit-status ok';
    await load(true);
    return true;
  }catch(e){fail(e.message||String(e));return false}
  finally{
    button.disabled=false;button.textContent='Save Selling Date Range';
    mainButton.disabled=false;
  }
}
async function saveBatchEdit(){
  if(!editData)return;
  const reason=String($('batchEditReason')&&$('batchEditReason').value||'').trim();
  if(reason.length<3){
    $('batchEditStatus').textContent='Correction Reason is required.';
    $('batchEditStatus').className='batch-edit-status error';
    if($('batchEditReason'))$('batchEditReason').focus();
    return;
  }
  const invalidInput=editRows.find(row=>['inZero','inPurchased','outZero','outPurchased'].some(key=>!Number.isFinite(row[key])||row[key]<0||Math.abs(row[key]*10000-Math.round(row[key]*10000))>0.000001));
  if(invalidInput){
    $('batchEditStatus').textContent=invalidInput.productName+': enter valid non-negative quantities (up to 4 decimals).';
    $('batchEditStatus').className='batch-edit-status error';return;
  }
  const opposite=editRows.find(row=>(row.inPurchased>0&&row.outPurchased>0)||(row.inZero>0&&row.outZero>0));
  if(opposite){
    $('batchEditStatus').textContent=opposite.productName+': use IN or OUT for each stock source, not both together.';
    $('batchEditStatus').className='batch-edit-status error';return;
  }
  editRows.forEach(recalculateBatchEditRow);
  const invalid=editRows.find(row=>Number(row.purchasedQty)<-0.000001||Number(row.zeroCostQty)<-0.000001||Number(row.purchasedQty)+0.000001<Number(row.minimumPurchasedQty||0)||Number(row.zeroCostQty)+0.000001<Number(row.minimumZeroCostQty||0));
  if(invalid){
    $('batchEditStatus').textContent=invalid.productName+': Adjustment OUT is higher than unused stock in this Batch.';
    $('batchEditStatus').className='batch-edit-status error';
    return;
  }
  const items=normalizedBatchEditItems(editRows);
  if(!items.length){
    $('batchEditStatus').textContent='A Batch must keep at least one Product.';
    $('batchEditStatus').className='batch-edit-status error';
    return;
  }

  const header=editData.headerEdit||{};
  const originalLocation=String(header.locationCode||editData.batch&&editData.batch.locationCode||'').trim();
  const originalSalesman=String(header.salesmanStaffId||'').trim();
  const originalDriver=String(header.driverStaffId||'').trim();
  const originalDriver2=String(header.driver2StaffId||'').trim();
  const originalDate=String(editData.batch&&editData.batch.batchDate||'').slice(0,10);
  const canEditHeader=header.canEditHeader===true;
  const driver2Select=$('batchEditDriver2');

  /*
   * Routing lock must never block Product corrections.
   * When a Batch already has used stock, the routing controls are disabled.
   * A disabled select can lose its displayed value if the original staff/location
   * is not present in the current option list (Driver 2 was the common case).
   * In locked mode preserve the original routing exactly and compare ONLY items.
   */
  const newLocation=canEditHeader
    ? String($('batchEditLocation')&&$('batchEditLocation').value||originalLocation).trim()
    : originalLocation;
  const newSalesman=canEditHeader
    ? String($('batchEditSalesman')&&$('batchEditSalesman').value||originalSalesman).trim()
    : originalSalesman;
  const newDriver=canEditHeader
    ? String($('batchEditDriver')&&$('batchEditDriver').value||originalDriver).trim()
    : originalDriver;
  const newDriver2=canEditHeader
    ? String(driver2Select?driver2Select.value:originalDriver2).trim()
    : originalDriver2;

  const headerChanged=canEditHeader&&(
    newLocation!==originalLocation||
    newSalesman!==originalSalesman||
    newDriver!==originalDriver||
    newDriver2!==originalDriver2
  );
  const itemsChanged=batchEditItemsChanged(items);
  const newDate=String($('batchEditDate')&&$('batchEditDate').value||'').trim();
  const dateChanged=newDate!==originalDate;
  const sellingFrom=String($('batchEditSellingFrom').value||'').slice(0,10);
  const sellingTo=String($('batchEditSellingTo').value||'').slice(0,10);
  const originalSellingFrom=String(editData.batch?.sellingDateFrom||'').slice(0,10);
  const originalSellingTo=String(editData.batch?.sellingDateTo||'').slice(0,10);
  const sellingChanged=sellingFrom!==originalSellingFrom||sellingTo!==originalSellingTo;
  if(!/^\d{4}-\d{2}-\d{2}$/.test(newDate)){
    $('batchEditStatus').textContent='Please select a valid Batch Date.';
    $('batchEditStatus').className='batch-edit-status error';
    return;
  }

  // Selling windows use an existing Admin-only RPC. Never send them to the
  // stock/routing correction RPC, which does not save the window.
  if(sellingChanged&&(headerChanged||itemsChanged||dateChanged)){
    $('batchEditStatus').textContent='You changed selling dates AND other Batch settings. Save Selling Date Range first, then Save Changes for stock/routing. They are separate audited operations.';
    $('batchEditStatus').className='batch-edit-status error';
    return;
  }
  if(!headerChanged&&!itemsChanged&&!dateChanged){
    if(sellingChanged){
      await saveBatchSellingDateRange();
      return;
    }
    $('batchEditStatus').textContent='No Batch changes were made.';
    $('batchEditStatus').className='batch-edit-status error';
    return;
  }
  if((headerChanged||dateChanged)&&!canEditHeader){
    $('batchEditStatus').textContent=header.blockReason||'Batch routing can no longer be changed.';
    $('batchEditStatus').className='batch-edit-status error';
    return;
  }
  if(headerChanged&&(!newSalesman||!newDriver||!newLocation)){
    $('batchEditStatus').textContent='Salesman, Driver 1 and Batch Location are required.';
    $('batchEditStatus').className='batch-edit-status error';
    return;
  }
  if(newDriver2&&newDriver2===newDriver){
    $('batchEditStatus').textContent='Driver 2 must be different from Driver 1.';
    $('batchEditStatus').className='batch-edit-status error';
    return;
  }

  let message='Save correction to '+editData.batch.batchId+'?';
  if(newSalesman!==originalSalesman)message+='\n\nSalesman: '+String(header.salesmanName||originalSalesman)+' → '+($('batchEditSalesman')?.selectedOptions?.[0]?.textContent||newSalesman);
  if(newDriver!==originalDriver)message+='\nDriver 1: '+String(header.driverName||originalDriver)+' → '+($('batchEditDriver')?.selectedOptions?.[0]?.textContent||newDriver);
  if(newDriver2!==originalDriver2)message+='\nDriver 2: '+String(header.driver2Name||'None')+' → '+($('batchEditDriver2')?.selectedOptions?.[0]?.textContent||'None');
  if(newLocation!==originalLocation)message+='\nLocation: '+originalLocation+' → '+newLocation;
  if(dateChanged)message+='\nBatch Date: '+bbShowDate(originalDate)+' → '+bbShowDate(newDate);
  if(itemsChanged)message+='\n\nStock adjustments will transfer purchased/zero-cost quantities between Warehouse and Batch; used quantities remain protected.';
  if(!confirm(message))return;

  const btn=$('batchEditSave');
  btn.disabled=true;btn.textContent='Saving Correction…';$('batchEditStatus').textContent='';
  try{
    // Re-read batch stock before saving to avoid applying stale adjustment inputs
    // to a batch that another user changed while this editor was open.
    if(itemsChanged){
      const fresh=await rpc('bb_stock_batch_edit_options',{p_batch_id:editData.batch.batchId});
      const original=Array.isArray(editData.items)?editData.items:[];
      const actual=Array.isArray(fresh.items)?fresh.items:[];
      const snapshot=rows=>rows.map(x=>[
        String(x.productCode),Number(x.purchasedIssuedQty||0),Number(x.zeroCostIssuedQty||0),
        Number(x.purchasedRemainingQty||0),Number(x.zeroCostRemainingQty||0)
      ]).sort((a,b)=>a[0].localeCompare(b[0]));
      if(JSON.stringify(snapshot(original))!==JSON.stringify(snapshot(actual))){
        throw Error('This Batch changed while editing. Close and reopen Batch Editor before applying adjustments.');
      }
      for(const row of editRows){
        const live=(fresh.products||[]).find(p=>p.productCode===row.productCode);
        if(row.purchasedQty-row.basePurchasedQty>Number(live?.warehousePurchasedQty||0)+0.000001 ||
           row.zeroCostQty-row.baseZeroCostQty>Number(live?.warehouseZeroCostQty||0)+0.000001){
          throw Error(row.productName+': insufficient Warehouse Purchased or Zero-Cost stock for Adjustment IN.');
        }
      }
    }
    const result=await rpc('bb_stock_edit_batch_correction',{p_payload:{
      batchId:editData.batch.batchId,
      requestId:'WEB-BATCH-EDIT-'+editData.batch.batchId+'-'+Date.now(),
      reason,
      salesmanStaffId:newSalesman,
      driverStaffId:newDriver,
      driver2StaffId:newDriver2,
      locationCode:newLocation,
      headerChanged,
      itemsChanged,
      dateChanged,
      batchDate:newDate,
      items
    }});
    const auditIds=[];
    const headerAudit=result&&result.headerResult&&result.headerResult.editId;
    const itemAudit=result&&result.itemsResult&&result.itemsResult.editId;
    const dateAudit=result&&result.dateResult&&result.dateResult.editId;
    if(headerAudit)auditIds.push(headerAudit);
    if(itemAudit)auditIds.push(itemAudit);
    if(dateAudit)auditIds.push(dateAudit);
    $('batchEditStatus').textContent='✅ Batch corrected'+(auditIds.length?' · Audit #'+auditIds.join(', #'):'');
    $('batchEditStatus').className='batch-edit-status ok';
    const id=editData.batch.batchId;
    setTimeout(async()=>{closeBatchEditor();await load(true);await openDetail(id)},450);
  }catch(e){
    $('batchEditStatus').textContent='❌ '+(e.message||String(e));
    $('batchEditStatus').className='batch-edit-status error';
  }finally{
    btn.disabled=false;btn.textContent='Save Changes';
  }
}
function basket(items,lines){
  const names=new Map((lines||[]).map(x=>[x.productCode,x.productName]));
  const totals=new Map();
  for(const x of items||[]) totals.set(x.productCode,(totals.get(x.productCode)||0)+Number(x.qty));
  return sortProducts([...totals].map(([productCode,count])=>({productCode,count,productName:names.get(productCode)||productCode})))
    .map((p,n)=>(!n?'':n%5?', ':'<br>')+'<span>'+esc(p.productName)+' <b>['+qty(p.count)+']</b></span>').join('')||'—';
}
async function openDetail(id){
 await import('../big-brother-products-editor/company-product-order.js?v=20261221-order1').then(()=>window.BBProductOrder.ready()).catch(()=>null);
  const ticket=++detailSeq;
  selected=id;
  try{
    const d=await rpc('bb_stock_batch_report',{p_batch_id:id,p_include_closed:true}),b=d.batch||{};
    if(ticket!==detailSeq)return;
    $('detailTitle').textContent=b.batchId||id;
    $('detailSub').textContent=[bbShowDate(b.batchDate),b.salesmanName,b.locationName].filter(Boolean).join(' · ');
    const canEdit=MODE!=='closed'&&b.canClose===true&&String(b.status||'').toUpperCase()!=='CLOSED';
    const canFinalize=b.closeEligible&&b.canClose&&MODE!=='closed';
    $('detailBody').innerHTML=
      '<div class="detail-kpis"><div><span>Sent</span><strong>'+qty(b.issuedQty)+'</strong></div><div><span>Sold</span><strong>'+qty(b.soldQty)+'</strong></div><div><span>Back</span><strong>'+qty(b.backSaleQty)+'</strong></div><div><span>Damage</span><strong>'+qty(b.damagedQty)+'</strong></div><div><span>Remaining</span><strong>'+qty(b.remainingQty)+'</strong></div><div><span>Status</span><strong>'+badge(b.status)+'</strong></div></div>'+
      '<div class="section"><h3>Batch Items</h3><div class="tablewrap"><table class="viewer-items"><thead><tr><th>#</th><th>Product</th><th class="num">Sent</th><th class="num">Sold</th><th class="num">Back</th><th class="num">Damage</th><th class="num">Other</th><th class="num">Remaining</th><th>Status</th></tr></thead><tbody>'+
      sortProducts(b.lines).map((x,n)=>'<tr><td>'+(n+1)+'</td><td><strong>'+esc(x.productName)+'</strong><div class="tiny">'+esc(x.productCode)+' · '+esc(x.unit)+'</div></td><td class="num">'+qty(x.issuedQty)+'</td><td class="num">'+qty(x.soldQty)+'</td><td class="num">'+qty(x.backSaleQty)+'</td><td class="num">'+qty(x.damagedQty)+'</td><td class="num">'+qty(x.otherOutQty)+'</td><td class="num remain">'+qty(x.remainingQty)+'</td><td>'+badge(x.itemStatus)+'</td></tr>').join('')+
      '</tbody></table></div></div>'+
      '<div class="section"><h3>Related Invoices</h3><div class="tablewrap"><table class="viewer-invoices"><thead><tr><th>#</th><th>Invoice</th><th>Date</th><th>Customer</th><th class="basket">Purchased Products</th><th class="num">Grand Total</th></tr></thead><tbody>'+
      ((b.invoices||[]).map((i,n)=>'<tr><td>'+(n+1)+'</td><td><strong>'+esc(i.invoiceNo)+'</strong></td><td>'+esc(bbShowDate(i.invoiceDate))+'</td><td>'+esc(i.customer||'—')+'</td><td class="basket">'+basket(i.products,b.lines)+'</td><td class="num">'+esc(i.currency||'USD')+' '+Number(i.grandTotal||0).toLocaleString(undefined,{minimumFractionDigits:2,maximumFractionDigits:2})+'</td></tr>').join('')||'<tr><td colspan="6" class="empty">No invoices yet.</td></tr>')+
      '</tbody></table></div></div>'+
      (b.status==='Closed'?'<div class="closed-note">Closed '+esc(bbShowDate(b.closedAt))+' · '+esc(b.closedByName||'')+'</div>':'')+
      (canEdit||canFinalize?'<div class="finalize batch-detail-actions">'+(canEdit?'<button id="editBatchBtn" class="btn ghost">✏ Edit Batch</button>':'')+(canFinalize?'<button id="finalizeBtn" class="btn primary">✅ Finalize & Move to Closed Batch</button>':'')+'</div>':'');
    $('overlay').classList.add('show');
    if($('editBatchBtn'))$('editBatchBtn').onclick=()=>openBatchEditor(id);
    if($('finalizeBtn'))$('finalizeBtn').onclick=()=>closeBatch(id);
  }catch(e){alert(e.message||e)}
}

async function closeBatch(id){if(!confirm('Finalize '+id+'? It will move to Closed Batch history.'))return;const btn=$('finalizeBtn');if(btn){btn.disabled=true;btn.textContent='Closing…'}try{await rpc('bb_stock_close_batch',{p_payload:{batchId:id,requestId:'WEB-CLOSE-'+id+'-'+Date.now()}});$('overlay').classList.remove('show');await load(true)}catch(e){alert(e.message||e);if(btn){btn.disabled=false;btn.textContent='✅ Finalize & Move to Closed Batch'}}}
async function load(force=false){if(loading)return;loading=true;try{$('sync').textContent='Refreshing…';const d=await rpc('bb_stock_batch_report',{p_batch_id:null,p_include_closed:MODE==='closed'});lastRevision=String(d.revision||'');rows=Array.isArray(d.batches)?d.batches:[];render();$('sync').textContent='Updated · '+new Date().toLocaleTimeString()}catch(e){$('body').innerHTML=`<tr><td colspan="11" class="empty error">${esc(e.message||e)}</td></tr>`;$('sync').textContent='Disconnected'}finally{loading=false}}
async function start(){shell();try{await ensure();await import('../big-brother-products-editor/company-product-order.js?v=20261221-order1').then(()=>window.BBProductOrder.ready()).catch(()=>null);await load(true);}catch(e){$('body').innerHTML=`<tr><td colspan="11" class="empty error">${esc(e.message||e)}</td></tr>`;$('sync').textContent='Sign in required'}}
document.addEventListener('keydown',e=>{
  if(e.key!=='Escape')return;
  if($('batchEditOverlay')?.classList.contains('show'))closeBatchEditor();
  else $('overlay').classList.remove('show');
});
document.addEventListener('focusin',e=>{if(e.target.matches('.batch-edit-qty'))e.target.select()});
const legacy=document.querySelector('head style');
if(legacy?.textContent.includes('.card>.tablewrap'))legacy.remove();
const style=document.createElement('style');
style.textContent=`#batchEditOverlay #adjustHead th:not(:nth-child(2)),
#batchEditOverlay #batchEditRows td.num{text-align:center!important;vertical-align:middle}
#batchEditOverlay #batchEditRows .batch-edit-qty{display:block;margin-inline:auto!important;text-align:center!important}
body{background:#eff4fa}
.page .tablewrap,.section .tablewrap{max-height:68dvh;overflow:auto}
body table{border-collapse:separate;border-spacing:0}
body table thead th,.modal .modal-head{background:#173c63!important;color:white!important}
.modal .modal-head :is(h2,.sub){color:white}
.modal .modal-head{position:sticky;top:0;z-index:6;padding:10px 14px}
body table thead th{position:sticky;top:0;z-index:3;font-size:12px}
body tbody tr{--row:white}
body tbody tr:nth-child(even){--row:#edf4fb}
body tbody tr:hover{--row:#d9eafb}
body table tbody tr td{background:var(--row);font-size:13px}
#body tr[data-id]{cursor:pointer}
#body td:nth-child(7){color:#14704c}
#body td:nth-child(8){color:#215fa3}
#body td:nth-child(9){color:#b33232}
#body td:nth-child(10){color:#965200}
#body .zero{color:#768599!important}
#kpis>div:nth-child(1),.detail-kpis>div:first-child{background:#dfecff}
#kpis>div:nth-child(2),.detail-kpis>div:nth-child(2){background:#dcf7e8}
#kpis>div:nth-child(3),.detail-kpis>div:nth-child(5){background:#fff0d2}
#kpis>div:nth-child(4){background:#d8f4f2}
.detail-kpis>div:nth-child(4){background:#ffe2df}
body .overlay{padding:1.5vw;align-items:center}
body .overlay .modal{width:96vw;max-height:95dvh;overflow:auto}
.basket{width:52%;white-space:normal;text-transform:none}
.basket span{display:inline-block;max-width:100%}
.basket b,summary{color:#18588f}
.phone{display:none}
#batchEditOverlay.waiting .batch-edit-body>:not(#batchEditStatus),#batchEditOverlay.waiting .batch-edit-actions{display:none}
#batchEditOverlay .batch-edit-header-grid{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:6px}
#batchEditOverlay .batch-edit-location{min-width:0;background:transparent;border:0;padding:0!important;margin:0!important}
#batchEditOverlay :is(label,.batch-edit-location-help,.batch-edit-warning){font-size:11px!important}
#batchEditOverlay :is(select,input[type=date],textarea){box-sizing:border-box;width:100%;min-width:0;min-height:36px!important;height:36px;font:13px Arial,sans-serif!important;border:1px solid #bdcede;border-radius:6px;padding:5px!important}
#batchEditOverlay summary{font-weight:bold;cursor:pointer;padding:8px 0}
#batchEditOverlay .batch-edit-tablewrap{display:block!important;overflow:auto;max-height:57dvh}
#batchEditOverlay .batch-edit-actions{position:sticky;bottom:0;background:white;z-index:4}
#batchEditOverlay .batch-edit-adjust-in{background:#e4f7ee}
#batchEditOverlay .batch-edit-adjust-out{background:#fff1df}
@media(max-width:760px){
body .page{padding:7px}
.top{display:flex;align-items:center;gap:4px;margin-bottom:6px}
.top .sub,.secure,.used{display:none}
.top h1{font-size:18px}
.top-actions{margin:0}
#kpis{grid-template-columns:1fr 1fr;gap:5px;margin-bottom:6px}
#kpis .kpi{padding:6px 9px}
#kpis strong{font-size:17px}
.toolbar{grid-template-columns:minmax(0,1fr) 118px;padding:6px;gap:4px}
.toolbar>*{min-width:0;width:100%}
.toolbar .sync{grid-column:1/-1}
.page table{min-width:0;width:max-content}
.page tr[data-id] td:nth-child(n+3):nth-child(-n+5),.page th:nth-child(n+3):nth-child(-n+5),.page tbody .tiny{display:none}
.page tr[data-id] td:nth-child(2),.page th:nth-child(2){position:sticky;left:0;min-width:140px;max-width:46vw;box-shadow:2px 0 3px #173c6314}
.page th:nth-child(2){z-index:5}
.page tr[data-id] td:nth-child(2){z-index:2;display:table-cell}
.phone{display:block;font-size:11px;line-height:1.45;color:#48617a}
.page tr[data-id] td:nth-child(2) strong{display:block}
body .overlay{padding:3px}
body .overlay .modal{width:100%;max-height:98dvh!important}
body table :is(th,td),body table tbody tr td{padding:7px 5px;font-size:12px}
#batchEditOverlay .batch-edit-header-grid{grid-template-columns:repeat(2,minmax(0,1fr))}
#batchEditOverlay .batch-edit-table{min-width:100%;width:100%}
#batchEditOverlay .batch-edit-table :is(td,th){padding:6px 2px;font-size:11px;white-space:normal;width:auto}
#batchEditOverlay .batch-edit-table .batch-edit-product{min-width:105px;overflow-wrap:anywhere}
#batchEditOverlay .batch-edit-table .batch-edit-qty{min-width:52px;width:100%;max-width:72px;font-size:16px;min-height:40px}
#batchEditOverlay .batch-edit-preview{font-size:10px;white-space:normal}
#batchEditOverlay .batch-edit-toolbar{grid-template-columns:minmax(0,1fr) auto}
#batchEditOverlay .batch-edit-actions{padding:6px 8px calc(6px + env(safe-area-inset-bottom))}
}
#batchEditOverlay .batch-edit-location-help:empty,#batchEditOverlay #batchEditSellingHelp+div:has(button[hidden]):has(span:empty){display:none}
#batchEditOverlay .batch-edit-body{padding:7px 10px}
#batchEditOverlay .batch-edit-header-help,#batchEditOverlay .batch-edit-warning{padding:5px;margin:5px 0}
#batchEditOverlay .batch-edit-reason{margin:5px 0}
#batchEditOverlay .batch-edit-location label{margin-bottom:2px}
#batchEditOverlay .batch-edit-toolbar{margin-top:4px}
#batchEditOverlay .batch-edit-tablewrap{margin-top:5px}
@media(max-width:760px){
#batchEditOverlay .batch-edit-table :is(th,td){font-size:10px}
#batchEditOverlay .batch-edit-table .batch-edit-product{min-width:92px}
#batchEditOverlay .batch-edit-table .batch-edit-qty{min-width:46px}
#batchEditOverlay .batch-edit-actions .btn{min-width:0;flex:1}
#batchEditOverlay .batch-edit-table .batch-edit-product strong{font-size:12px}
#batchEditOverlay .batch-edit-table .batch-edit-product{position:sticky;left:0;z-index:1}
#batchEditOverlay .batch-edit-table th:nth-child(2){left:0;z-index:4}
}
`;
document.head.append(style);
start();
})();
