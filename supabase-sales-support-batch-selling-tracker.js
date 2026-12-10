/* BIG BROTHER — Sales Support Batch Selling Tracker menu V1 */
(function(){
'use strict';

const ROUTE='sales-support-batch-selling-tracker';
const DESKTOP_URL='https://angsokhey11-cloud.github.io/big-brother-batch-selling-tracker/?embed=1&v=20261107-no-10sec-tracker-poll-v6';
const MOBILE_URL='https://angsokhey11-cloud.github.io/big-brother-batch-selling-tracker/mobile.html?embed=1&v=20261107-no-10sec-tracker-poll-v6';
function trackerUrl(){
  const mobile=window.matchMedia?.('(max-width:700px)')?.matches
    || /Android|iPhone|iPad|iPod|Mobile/i.test(navigator.userAgent||'');
  return mobile?MOBILE_URL:DESKTOP_URL;
}
let restoreDone=false;
let profileWatchTimer=null;
let profileWatchStartedAt=0;

const key=v=>String(v||'').trim().toLowerCase();
function profile(){return window.BBDashboardAdapter?.getProfile?.()||null}
function canView(){
  const p=profile();
  if(!p)return false;
  // Editor is allowed to VIEW this one read-only tracker across all pending
  // batches. This does not grant Admin or other route permissions.
  if(p?.user?.isAdmin===true||key(p?.user?.role)==='editor')return true;
  const mods=Array.isArray(p?.modules)?p.modules:[];
  const g=mods.find(x=>key(x.moduleKey)==='*')
    ||mods.find(x=>key(x.moduleKey)==='route.sales-support-batch-selling-tracker');
  return g?.canView===true;
}
function ensureMenu(){
  const submenu=document.getElementById('salesSupportSubmenu');
  if(!submenu)return false;

  let btn=document.getElementById('navSalesSupportBatchSellingTracker');
  if(!btn){
    btn=document.createElement('button');
    btn.type='button';
    btn.id='navSalesSupportBatchSellingTracker';
    btn.textContent='🔎 Batch Selling Tracker';
    btn.addEventListener('click',()=>open(true));

    const stock=document.getElementById('navSalesSupportYourStock');
    const customer=document.getElementById('navSalesSupportYourCustomer');
    if(stock?.parentNode===submenu)stock.insertAdjacentElement('afterend',btn);
    else if(customer?.parentNode===submenu)customer.insertAdjacentElement('afterend',btn);
    else submenu.appendChild(btn);
  }

  const allowed=canView();
  btn.hidden=!allowed;
  btn.style.display=allowed?'':'none';
  // The legacy group guards inspect inline launchers only. This independently
  // authorized dynamic button must also count when its siblings are denied.
  if(allowed){
    const group=document.getElementById('salesSupportNavGroup');
    group?.classList.remove('bb-auth-hidden','bb-subperm-group-hidden');
  }
  return true;
}
function markActive(){
  document.querySelectorAll('.nav-submenu button.active,.shell-nav-link.active').forEach(el=>el.classList.remove('active'));
  document.getElementById('navSalesSupportBatchSellingTracker')?.classList.add('active');

  const submenu=document.getElementById('salesSupportSubmenu');
  const menuBtn=document.getElementById('salesSupportMenuButton');
  if(submenu)submenu.classList.add('open');
  if(menuBtn){
    menuBtn.classList.add('open');
    menuBtn.setAttribute('aria-expanded','true');
    const arrow=menuBtn.querySelector('.nav-arrow');
    if(arrow)arrow.textContent='▲';
  }
}
function persist(){
  try{
    const u=new URL(location.href);
    u.searchParams.set('module',ROUTE);
    u.searchParams.set('autoload','1');
    history.pushState({module:ROUTE},'',u.pathname+u.search+u.hash);
  }catch(_){}
}
function deny(){
  try{
    document.getElementById('bbBatchSellingTrackerToast')?.remove();
    const el=document.createElement('div');
    el.id='bbBatchSellingTrackerToast';
    el.textContent='Access denied for Batch Selling Tracker.';
    el.style.cssText='position:fixed;right:18px;bottom:18px;z-index:1000000;background:#7a271a;color:#fff;padding:11px 14px;border-radius:10px;box-shadow:0 10px 30px rgba(0,0,0,.18);font:800 12px Arial';
    document.body.appendChild(el);
    setTimeout(()=>el.remove(),2600);
  }catch(_){}
}
function open(updateUrl=true){
  ensureMenu();
  if(!canView()){deny();return false}

  const home=document.getElementById('dashboardHome');
  const workspace=document.getElementById('moduleWorkspace');
  const frame=document.getElementById('moduleFrame');
  if(!workspace||!frame)return false;

  if(home)home.hidden=true;
  workspace.hidden=false;
  frame.src=trackerUrl();
  markActive();
  if(updateUrl!==false)persist();
  return true;
}
function restore(){
  if(restoreDone)return;
  let route='';
  let autoload='';
  try{
    const q=new URLSearchParams(location.search);
    route=q.get('module')||'';
    autoload=q.get('autoload')||'';
  }catch(_){}
  if(route===ROUTE&&autoload==='1'){
    if(!profile())return;
    restoreDone=true;
    setTimeout(()=>open(false),60);
  }
}
function syncWhenProfileReady(){
  ensureMenu();
  restore();

  if(profile()){
    if(profileWatchTimer){
      clearInterval(profileWatchTimer);
      profileWatchTimer=null;
    }
    return true;
  }
  return false;
}

function startProfileWatch(){
  if(profileWatchTimer)return;
  profileWatchStartedAt=Date.now();

  syncWhenProfileReady();

  profileWatchTimer=setInterval(()=>{
    if(syncWhenProfileReady())return;

    if(Date.now()-profileWatchStartedAt>20000){
      clearInterval(profileWatchTimer);
      profileWatchTimer=null;
    }
  },250);
}

function install(){
  ensureMenu();
  restore();
  startProfileWatch();
}
window.BBBatchSellingTracker={open,canView,ensureMenu,syncWhenProfileReady};
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',install,{once:true});
else install();

window.addEventListener('focus',syncWhenProfileReady);
document.addEventListener('visibilitychange',()=>{
  if(document.visibilityState==='visible')syncWhenProfileReady();
});

window.addEventListener('popstate',()=>{
  try{
    const q=new URLSearchParams(location.search);
    if(q.get('module')===ROUTE)open(false);
  }catch(_){}
});

setTimeout(syncWhenProfileReady,300);
setTimeout(syncWhenProfileReady,1200);
setTimeout(syncWhenProfileReady,3000);
})();