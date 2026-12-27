/* Shared by the planners and Stock Flow. Class quantities stay with the stock ledger. */
(()=>{
'use strict';
const round=n=>Math.round(n*1e6)/1e6;
const today=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Phnom_Penh'}).format(new Date());
function format(d){return d==='unknown'?'Expiry unknown':d?new Intl.DateTimeFormat('en-GB',{day:'2-digit',month:'short',year:'numeric',timeZone:'UTC'}).format(new Date(d+'T00:00:00Z')).replaceAll(' ','-').replace('Sept','Sep'):''}
function order(lots,mode,day){
 return lots.filter(x=>x.qty>0&&(x.expiryDate==='unknown'||x.expiryDate>=day)).sort((a,b)=>{
 if(a.expiryDate===b.expiryDate)return 0;
 if(a.expiryDate==='unknown')return 1;
 if(b.expiryDate==='unknown')return -1;
 return a.expiryDate.localeCompare(b.expiryDate)*(mode==='LEFO'?-1:1)
 })
}
function allocate(lots,qty,mode,day,keep=[]){
 let left=round(qty),out=[];
 const pool=order(lots,mode,day).map(x=>({...x}));
 function take(d,n,manual){
  const lot=pool.find(x=>x.expiryDate===(manual?'unknown':d));
  const q=round(Math.min(left,lot?.qty||0,n));if(!(q>0))return;
  let row=out.find(p=>p.expiryDate===d&&!!p.manual===!!manual);
  if(!row)out.push(row={expiryDate:d,qty:0,...(manual?{manual:true}:{})});
  row.qty=round(row.qty+q);left=round(left-q);lot.qty=round(lot.qty-q)
 }
 for(const x of keep)take(x.expiryDate,+x.qty,x.manual);
 for(const x of pool)take(x.expiryDate,x.qty,false);
 return out
}
const sum=parts=>round(parts.reduce((n,x)=>n+Number(x.qty),0));
function validate(lots,parts,qty,mode,day){
 const avail=new Map(lots.map(x=>[x.expiryDate,+x.qty]));
 for(const p of parts){
 const d=p.manual?'unknown':p.expiryDate;
 if(!(+p.qty>0)||!Number.isFinite(+p.qty)||!avail.has(d))return 'Review expiry quantities';
 if(p.manual&&(mode!=='LEFO'||!/^\d{4}-\d{2}-\d{2}$/.test(p.expiryDate)))return 'Enter the actual expiry';
 if(p.expiryDate!=='unknown'&&p.expiryDate<day)return 'Expired · review damage';
 avail.set(d,round(avail.get(d)-p.qty));if(avail.get(d)<0)return 'Expiry balance exceeded';
 }
 return sum(parts)!==round(qty)||!(qty>0)?'Allocate '+qty+' units':''
}
function tag(t,txt,cls){const n=document.createElement(t);if(txt!=null)n.textContent=txt;if(cls)n.className=cls;return n}
function create(rpc){
 const cache=new Map();
 function load(src){
 if(!cache.has(src)){
 const req=rpc('bb_flow_plan_lots',{p_source:src}).catch(e=>{if(cache.get(src)===req)cache.delete(src);throw e});
 cache.set(src,req)
 }
 return cache.get(src)
 }
 function mount(host,config){
 const {src,code,mode,qty,day=()=>today(),compact=false,seed,seedQty,onChange=()=>{}}=config;
 let lots=[],parts=seed?.map(p=>({...p}))||[],manual=!!parts.length,loaded=false,lastQty=seedQty??+qty(),failure='';
 const shell=tag('details',null,'lot-box'),label=tag('summary','Loading dates…'),body=tag('div',null,'lot-body');
 shell.append(label,body);host.append(shell);
 const action=(name,fn)=>{let b=tag('button',name);b.type='button';b.onclick=fn;return b};
 function status(){
 const err=validate(lots,parts,+qty(),mode,day());
 const unk=parts.some(p=>p.expiryDate==='unknown');
 const summary=parts.length===1?format(parts[0].expiryDate):parts.length+' dates';
 label.textContent=failure||(!loaded?'Loading dates…':!+qty()?'Enter quantity':compact?(err?'Review':unk?'Unknown':summary):(manual?'Manual':mode)+' · '+summary+' · '+sum(parts)+'/'+qty()+(err?' · '+err:unk?' · Check dates':''));
 label.title=err||summary;label.dataset.tone=failure||err?'bad':unk?'warn':'ok';
 onChange(parts.map(p=>({...p})),failure||err,manual)
 }
 function draw(){
 body.replaceChildren();
 const h=tag('div',null,'lot-grid');for(const x of ['Expiry','Available','Allocated'])h.append(tag('b',x));body.append(h);
 for(const lot of [...order(lots,mode,day()),...lots.filter(l=>l.expiryDate!=='unknown'&&l.expiryDate<day())]){
 const d=lot.expiryDate,row=tag('div',null,'lot-grid'),f=tag('input');
 const expired=d!=='unknown'&&d<day();
 row.append(tag('span',format(d)+(expired?' · expired':'')),tag('span',lot.qty),f);
 f.type='number';f.min='0';f.max=lot.qty;f.step='any';f.inputMode='decimal';f.placeholder='0';f.disabled=expired;
 f.setAttribute('aria-label',code+' allocation '+format(d));f.value=parts.find(p=>p.expiryDate===d&&!p.manual)?.qty||'';
 f.oninput=()=>{manual=true;parts=parts.filter(p=>p.manual||p.expiryDate!==d);if(f.value!==''&&+f.value!==0)parts.push({expiryDate:d,qty:+f.value});status()};
 body.append(row)
 }
 if(mode==='LEFO'&&lots.some(l=>l.expiryDate==='unknown')){
  for(const p of parts.filter(p=>p.manual)){
   const row=tag('div',null,'lot-manual'),date=tag('input'),count=tag('input');
   date.type='date';date.value=p.expiryDate;date.setAttribute('aria-label','Actual return expiry');date.onchange=()=>{p.expiryDate=date.value;status()};
   count.type='number';count.min=0;count.step='any';count.value=p.qty;count.setAttribute('aria-label','Actual return quantity');count.oninput=()=>{p.qty=+count.value;status()};
   row.append(date,count,action('Remove',()=>{parts=parts.filter(x=>x!==p);draw()}));body.append(row)
  }
  body.append(action('+ Actual date',()=>{manual=true;const unknown=parts.find(p=>p.expiryDate==='unknown');parts=parts.filter(p=>p!==unknown);parts.push({expiryDate:'',manual:true,qty:unknown?.qty||Math.max(0,qty()-sum(parts))});draw()}))
 }
 body.append(action('Reset '+mode,()=>{manual=false;parts=allocate(lots,qty(),mode,day());draw()}));status()
 }
 function update(){
 if(!loaded)return;
 const next=+qty();
 if(next!==lastQty||!manual){parts=allocate(lots,next,mode,day(),manual?parts:[]);lastQty=next}
 draw()
 }
 async function refresh(){
 try{const data=await load(src);lots=data[code]?.lots||[];loaded=true;failure='';update()}
 catch(e){failure='Dates unavailable';label.textContent=failure;body.replaceChildren(action('Retry',refresh));label.dataset.tone='bad';onChange([],failure,manual)}
 }
 refresh();
 return {shell,body,label,update,read(q=qty()){
 if(!loaded||failure)throw Error(code+' · Review source dates first.');
 if(lastQty!==+q)update();
 const err=validate(lots,parts,q,mode,day());if(err)throw Error(code+' · '+err);
 return parts.map(x=>({...x}))
 }}
 }
 return {mount,load,clear:()=>cache.clear()}
}
function report(x){return (x.expiryParts||[]).map(p=>'   • '+format(p.expiryDate)+' — '+p.qty).join('\n')}
window.BBLots={create,format,today,allocate,validate,report};
})();
