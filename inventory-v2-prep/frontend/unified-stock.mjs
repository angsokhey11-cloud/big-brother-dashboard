// Shared quantity-only client contract for responsive PWA/native webviews.
// Not loaded by production. The authenticated server must advertise V2.
// The browser never passes a purchased/free stock split or any carrying cost.
const SCALE = 1_000_000;
function units(value) {
  const n = Number(value);
  const s = Math.round(n * SCALE);
  if (value == null || value === '' || !Number.isFinite(n) || n < 0 ||
      !Number.isSafeInteger(s) || Math.abs(n * SCALE - s) > 1e-5) throw Error('Invalid quantity');
  return s;
}
function date(value) {
  if (value === 'unknown') return value;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) throw Error('Invalid expiry date');
  const d = new Date(value+'T00:00:00Z');
  if (!Number.isFinite(+d) || d.toISOString().slice(0, 10) !== value) throw Error('Invalid expiry date');
  return value;
}
export function parseScopePlan(data, code) {
  const x = data?.[code];
  if (!x || x.inventoryCostVersion !== 2 || !Array.isArray(x.lots)) throw Error('Unified inventory unavailable. Refresh the source.');
  const quantity = units(x.quantity);
  const seen = new Set();
  const lots = x.lots.map(l => {
    const expiryDate = date(l.expiryDate), qty = units(l.qty);
    if (qty <= 0 || seen.has(expiryDate)) throw Error('Invalid or duplicated expiry balance');
    seen.add(expiryDate); return {expiryDate, qty: qty / SCALE};
  });
  if (lots.reduce((n, l) => n + units(l.qty), 0) !== quantity) throw Error('Unified expiry quantity mismatch. Refresh the source.');
  // Intentionally do not copy any compatibility purchased/zero fields.
  return {productCode:code,quantity:quantity/SCALE,lots};
}
export function allocate(plan, quantity, day, {allowExpired=false}={}) {
  let remaining=units(quantity);
  const now=date(day);
  if (now==='unknown') throw Error('Business date required');
  const lots=plan.lots.filter(l=>allowExpired||l.expiryDate==='unknown'||l.expiryDate>=now)
    .sort((a,b)=>a.expiryDate==='unknown'?1:b.expiryDate==='unknown'?-1:a.expiryDate.localeCompare(b.expiryDate));
  const out=[];
  for (const l of lots) {
    if (!remaining) break;
    const take=Math.min(remaining,units(l.qty));
    if (take) out.push({expiryDate:l.expiryDate,qty:take/SCALE});
    remaining-=take;
  }
  if (remaining) throw Error('Insufficient eligible stock');
  return out;
}
export function validate(plan, qty, parts, day, {allowExpired=false,allowManualUnknown=false}={}) {
  const required=units(qty), remaining=new Map(plan.lots.map(l=>[l.expiryDate,units(l.qty)]));
  if (required<=0 || required>units(plan.quantity) || !Array.isArray(parts)) throw Error('Review quantity');
  const now=date(day);if(now==='unknown')throw Error('Business date required');
  let total=0;
  const result=parts.map(p=>{
    const d=date(p.expiryDate), q=units(p.qty), manual=p.manual===true;
    if (manual && (!allowManualUnknown || d==='unknown')) throw Error('Manual expiry requires an unknown source and a verified date');
    const source=manual?'unknown':d;
    if (!allowExpired && d!=='unknown' && d<now) throw Error('Expired stock; review damage');
    if (q<=0 || (remaining.get(source)??0)<q) throw Error('Expiry quantity exceeded. Refresh available stock.');
    remaining.set(source,remaining.get(source)-q);total+=q;
    return {expiryDate:d,qty:q/SCALE,...(manual?{manual:true}:{})};
  });
  if (total!==required) throw Error('Expiry quantities must equal total quantity');
  return result;
}
export function buildLine(plan, qty, parts, day, opts) {
  return {productCode:plan.productCode,qty:units(qty)/SCALE,expiryParts:validate(plan,qty,parts,day,opts)};
}
// Mount a compact, keyboard/touch-friendly quantity/expiry editor. The caller
// provides the existing product picker, authorized scope, and save action.
// It is deliberately independent of the old split quantity controls.
export function mountUnifiedQuantity(host,{plan,day,initialQty=0,allowExpired=false,onChange=()=>{}}) {
  if (!host?.ownerDocument) throw Error('Quantity editor host missing');
  const doc=host.ownerDocument, make=(t,txt)=>{const e=doc.createElement(t);if(txt!=null)e.textContent=txt;return e};
  const opts={allowExpired};const box=make('section');box.className='bb-unified-quantity';
  const label=make('label','Quantity'), qty=make('input');qty.type='number';qty.min='0';qty.max=String(plan.quantity);qty.step='any';qty.inputMode='decimal';qty.value=initialQty||'';
  label.append(qty);const available=make('span','Available: '+plan.quantity);available.className='bb-unified-available';
  const dates=make('div');dates.className='bb-unified-dates';
  const error=make('p');error.setAttribute('role','status');error.setAttribute('aria-live','polite');
  const reset=make('button','Auto allocate expiry');reset.type='button';
  box.append(label,available,dates,reset,error);host.replaceChildren(box);
  let parts=[];
  function report() {
    try{const value=buildLine(plan,qty.value,parts,day(),opts);error.textContent='';onChange(value,null);return value}
    catch(e){error.textContent=e.message;onChange(null,e.message);return null}
  }
  function draw() {
    dates.replaceChildren();
    for(const lot of plan.lots) {
      const row=make('label');row.className='bb-unified-date';const caption=make('span',lot.expiryDate==='unknown'?'Expiry unknown':new Intl.DateTimeFormat('en-GB',{day:'2-digit',month:'short',year:'numeric',timeZone:'UTC'}).format(new Date(lot.expiryDate+'T00:00:00Z')).replaceAll(' ','-').replace('Sept','Sep'));
      const balance=make('small',String(lot.qty));const f=make('input');f.type='number';f.inputMode='decimal';f.min='0';f.max=String(lot.qty);f.step='any';f.value=parts.find(p=>p.expiryDate===lot.expiryDate)?.qty||'';
      f.disabled=!allowExpired&&lot.expiryDate!=='unknown'&&lot.expiryDate<day();
      f.setAttribute('aria-label','Quantity for '+caption.textContent);
      f.addEventListener('input',()=>{parts=parts.filter(p=>p.expiryDate!==lot.expiryDate);if(f.value!==''&&Number(f.value)!==0)parts.push({expiryDate:lot.expiryDate,qty:Number(f.value)});report()});
      row.append(caption,balance,f);dates.append(row);
    }
    report();
  }
  function auto(){try{parts=allocate(plan,qty.value||0,day(),opts)}catch{parts=[]}draw()}
  qty.addEventListener('input',auto);reset.addEventListener('click',auto);auto();
  return {read(){return buildLine(plan,qty.value,parts,day(),opts)},refreshDate:auto};
}
