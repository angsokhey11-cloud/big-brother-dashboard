/* BIG BROTHER Accounting Periods — staged API client, no mock write fallback. */
(()=>{
'use strict';
const SB_URL='https://sjfhlaclgmkwwofzstok.supabase.co',SB_KEY='sb_publishable_w762jR65CWwlO30fKQsYOw_6L9grx8S',SESSION_KEY='BB_SUPABASE_DEV_SESSION_V1';
const $=id=>document.getElementById(id);
const el=(tag,text,cls)=>{const v=document.createElement(tag);if(text!==undefined)v.textContent=text;if(cls)v.className=cls;return v;};
const month=new Intl.DateTimeFormat('en-GB',{month:'long',year:'numeric',timeZone:'UTC'});
const dateFmt=new Intl.DateTimeFormat('en-GB',{day:'2-digit',month:'short',year:'numeric',timeZone:'UTC'});
const timeFmt=new Intl.DateTimeFormat('en-GB',{day:'2-digit',month:'short',year:'numeric',hour:'2-digit',minute:'2-digit',timeZone:'Asia/Phnom_Penh'});
const date=s=>dateFmt.format(new Date(s+'T00:00:00Z')).replace(/ /g,'-');
let data=null,busy=false,pending=null,seq=0;
const currentYear=Number(new Intl.DateTimeFormat('en-GB',{year:'numeric',timeZone:'Asia/Phnom_Penh'}).format());
const readSession=()=>{try{return JSON.parse(localStorage.getItem(SESSION_KEY)||'null');}catch(_){return null;}};
async function unpack(r){let j={};try{j=await r.json();}catch(_){}if(!r.ok)throw Error(j.message||j.error_description||'Request failed ('+r.status+')');return j;}
async function session(force=false){
 const initial=readSession(),token=initial?.access_token;
 if(!token)throw Error('Please sign in from the BIG BROTHER Dashboard.');
 if(!force&&Number(initial.expires_at||0)>Math.floor(Date.now()/1000)+45)return initial;
 const rotate=async()=>{
  const latest=readSession();
  if(latest?.access_token&&latest.access_token!==token&&Number(latest.expires_at||0)>Math.floor(Date.now()/1000)+30)return latest;
  if(!latest?.refresh_token)throw Error('Session expired. Sign in again.');
  const response=await fetch(SB_URL+'/auth/v1/token?grant_type=refresh_token',{method:'POST',headers:{apikey:SB_KEY,'Content-Type':'application/json'},body:JSON.stringify({refresh_token:latest.refresh_token}),cache:'no-store'});
  if(!response.ok){
   const newest=readSession();
   if(newest?.access_token!==latest.access_token&&Number(newest?.expires_at||0)>Math.floor(Date.now()/1000)+30)return newest;
  }
  const next=await unpack(response);
  if(!next.expires_at&&next.expires_in)next.expires_at=Math.floor(Date.now()/1000)+Number(next.expires_in);
  localStorage.setItem(SESSION_KEY,JSON.stringify(next));return next;
 };
 return navigator.locks?.request?navigator.locks.request('BB_SUPABASE_DEV_SESSION_REFRESH_V1',rotate):rotate();
}
async function rpc(name,body){
 if(navigator.onLine===false)throw Error('Online connection required.');
 let s=await session();
 const send=()=>fetch(SB_URL+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:SB_KEY,Authorization:'Bearer '+s.access_token,'Content-Type':'application/json'},body:JSON.stringify(body),cache:'no-store'});
 let response=await send();if(response.status===401){s=await session(true);response=await send();}
 return unpack(response);
}
function message(text,error=false){$('message').textContent=text;$('message').className=error?'error':'';}
function render(){
 const periods=$('periods'),history=$('history'),notice=$('notice');
 periods.replaceChildren();history.replaceChildren();
 notice.hidden=!!data?.ready;
 notice.textContent=data?.reason||'Accounting Periods are not yet available.';
 $('refresh').disabled=busy;$('year').disabled=busy;
 if(!data)return;
 for(const m of data.periods||[]){
  const row=el('div',undefined,'period'),name=el('div');
  name.append(el('strong',month.format(new Date(m.start+'T00:00:00Z'))),el('div',date(m.start)+' – '+date(m.end),'date'));
  const status=el('div');status.append(el('span',({OPEN:'Open',CLOSED:'Closed',FUTURE:'Upcoming',UNMANAGED:'Outside managed periods'})[m.status]||'Unknown','status '+String(m.status).toLowerCase()));
  const action=el('div',undefined,'action');
  if(m.status==='OPEN'||m.status==='CLOSED'){
   const b=el('button',m.status==='CLOSED'?'Reopen':'Close Period',m.status==='CLOSED'?'':'primary');
   b.disabled=busy||navigator.onLine===false||!data.ready||!(m.canClose||m.canReopen);
   if(m.needsReconciliation)b.title='Reconciliation required';b.addEventListener('click',()=>confirm(m));action.append(b);
   if(m.needsReconciliation)action.append(el('div','Reconciliation required','date'));
  }
  row.append(name,status,action);periods.append(row);
 }
 if(!(data.periods||[]).length)periods.append(el('div','No initialized periods.','history muted'));
 for(const h of data.history||[]){
  const row=el('div',undefined,'history-row');
  row.append(el('strong',(h.action==='CLOSE'?'Closed ':'Reopened ')+month.format(new Date(h.period_start+'T00:00:00Z'))),el('div',String(h.actor_name||'Admin')+' · '+timeFmt.format(new Date(h.created_at)),'date'),el('div',h.reason));history.append(row);
 }
 if(!(data.history||[]).length)history.append(el('div','No period activity in this year.','muted'));
}
async function load(){
 const id=++seq;busy=true;data=null;message('Loading accounting periods…');render();
 try{
  const result=await rpc('bb_accounting_periods_v1',{p_year:Number($('year').value)});
  if(id!==seq)return;
  data=result;message('');
 }catch(e){if(id!==seq)return;message(e.message,true);}
 finally{if(id===seq){busy=false;render();}}
}
function confirm(m){
 if(busy||!data?.ready||navigator.onLine===false||!(m.canClose||m.canReopen))return;
 const action=m.canReopen?'REOPEN':'CLOSE';
 pending={p_action:action,p_month:m.start,p_revision:data.revision,p_request_id:crypto.randomUUID()};
 $('dialogTitle').textContent=(action==='REOPEN'?'Reopen ':'Close ')+month.format(new Date(m.start+'T00:00:00Z'));
 $('dialogText').textContent=action==='REOPEN'?'This also reopens later closed accounting periods. Their balances must be reconciled again before closing.':'This prevents new or changed financial entries dated in this period. Current-period activity can continue.';
 $('reason').value='';$('confirm').returnValue='';$('confirm').showModal();
}
$('confirm').addEventListener('close',async()=>{
 const request=pending;pending=null;
 if($('confirm').returnValue!=='confirm'||!request||busy)return;
 const reason=$('reason').value.trim();if(!reason){message('A reason is required.',true);return;}
 if(navigator.onLine===false){message('Online connection required. No action queued.',true);return;}
 busy=true;render();message('Saving period…');
 try{
  const result=await rpc('bb_accounting_period_transition_v1',{...request,p_reason:reason});
  if(result?.success!==true)throw Error('Period transition was not confirmed.');
  await load();if(data)message('Period updated.');else message('Period updated, but the refreshed list could not be loaded. Refresh before another action.',true);
 }catch(e){data=null;busy=false;render();message(e.message+' — refresh the period list before trying again.',true);}
 finally{busy=false;render();}
});
for(let y=currentYear+1;y>=2000;y--){const o=el('option',String(y));o.value=y;$('year').append(o);}
$('year').value=String(currentYear);$('year').addEventListener('change',load);$('refresh').addEventListener('click',load);
addEventListener('offline',()=>{render();message('Offline. Period actions are unavailable.',true);});
addEventListener('online',load);load();
})();
