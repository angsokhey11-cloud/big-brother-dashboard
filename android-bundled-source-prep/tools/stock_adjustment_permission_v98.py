"""Stock Adjustment permission integration, exact scoped deltas from V97/0.3.109."""
import json,re
from pathlib import Path
PATCHES=json.loads("{\"big-brother-dashboard/mobile.js\":[[\"  'stock-keyin':{tab:\",\"  'stock-adjustment':{tab:'stock',icon:'⚖️',label:'Stock Adjustment',url:'https://angsokhey11-cloud.github.io/big-brother-stock-managemenet/adjustment-mobile.html?embed=1&v=20270102-adjustment-permission'},\\n  'stock-keyin':{tab:\"],[\"if(!canRoute(route)){toast('Access denied for this function.');return false}\",\"if(!canRoute(route)){toast('Access denied for this function.');return false}\\n  if(route==='stock-adjustment'&&window.BBMobileOfflineWorkspaceV1?.canUseNetwork()===false){toast('Stock Adjustment requires an online connection.');return false;}\"]],\"big-brother-dashboard/mobile-main-menu-v3.js\":[[\" 'stock-keyin':['Stock'\",\" 'stock-adjustment':['Stock','⚖️','Stock Adjustment'],\\n 'stock-keyin':['Stock'\"],[\" 'stock-keyin':'https://\",\" 'stock-adjustment':'https://angsokhey11-cloud.github.io/big-brother-stock-managemenet/adjustment-mobile.html?embed=1&v=20270102-adjustment-permission',\\n 'stock-keyin':'https://\"],[\"function renderDirect(route){\\n\",\"function renderDirect(route){\\n if(route==='stock-adjustment'&&(!window.BBMobileLiveRoutesV1?.url(route)||window.BBMobileOfflineWorkspaceV1?.canUseNetwork()===false)){const notice=$('toast');if(notice){notice.textContent='Stock Adjustment requires View permission and an online connection.';notice.hidden=false;setTimeout(()=>notice.hidden=true,3000)}return false;}\\n\"]],\"big-brother-dashboard/mobile-main-menu-stockcontrol-v5.js\":[[\" 'stock-keyin':['Stock'\",\" 'stock-adjustment':['Stock','⚖️','Stock Adjustment'],\\n 'stock-keyin':['Stock'\"],[\" 'stock-keyin':'https://\",\" 'stock-adjustment':'https://angsokhey11-cloud.github.io/big-brother-stock-managemenet/adjustment-mobile.html?embed=1&v=20270102-adjustment-permission',\\n 'stock-keyin':'https://\"],[\"function renderDirect(route,forceLive=false){\\n\",\"function renderDirect(route,forceLive=false){\\n if(route==='stock-adjustment'&&(!window.BBMobileLiveRoutesV1?.url(route)||window.BBMobileOfflineWorkspaceV1?.canUseNetwork()===false)){const notice=$('toast');if(notice){notice.textContent='Stock Adjustment requires View permission and an online connection.';notice.hidden=false;setTimeout(()=>notice.hidden=true,3000)}return false;}\\n\"],[\"function openDirect(route,push=true,forceLive=false){\\n\",\"function openDirect(route,push=true,forceLive=false){\\n if(route==='stock-adjustment'&&(!window.BBMobileLiveRoutesV1?.url(route)||window.BBMobileOfflineWorkspaceV1?.canUseNetwork()===false)){const notice=$('toast');if(notice){notice.textContent='Stock Adjustment requires View permission and an online connection.';notice.hidden=false;setTimeout(()=>notice.hidden=true,3000)}return false;}\\n\"]],\"big-brother-dashboard/supabase-dashboard-adapter-core-v1.3.js\":[[\"'stock-adjustment':{module:'Stock Management',action:'create'}\",\"'stock-adjustment':{module:'route.stock-adjustment',action:'view'}\"]],\"big-brother-dashboard/supabase-submenu-permissions.js\":[[\"'stock-keyin','stock-damaged'\",\"'stock-keyin','stock-adjustment','stock-damaged'\"]],\"big-brother-dashboard/mobile-function-icons-v1.js\":[[\"'stock-keyin':'arrow-left-right'\",\"'stock-adjustment':'arrow-left-right','stock-keyin':'arrow-left-right'\"]],\"big-brother-stock-managemenet/adjustment.html\":[[\"snapshot=null;$('saveBtn').disabled=true;$('expiryAdjustBtn').hidden=true\",\"snapshot=null;$('saveBtn').disabled=true;$('addBtn').disabled=true;$('expiryAdjustBtn').hidden=true\"],[\"snapshot=data;$('expiryAdjustBtn')\",\"snapshot=data;$('addBtn').disabled=data.canCreateAdjustment!==true;$('expiryAdjustBtn')\"],[\"setStatus('Stock Swap ready · '+(data.locationName||data.locationCode||'Warehouse')+(v2()?' · Unified inventory.':' · Purchased stock only.'),'ok');\",\"setStatus((data.canCreateAdjustment===true?'Stock Swap ready':'View only · Create permission required')+' · '+(data.locationName||data.locationCode||'Warehouse')+(v2()?' · Unified inventory.':' · Purchased stock only.'),data.canCreateAdjustment===true?'ok':'warn');\"],[\"if(v2()){if((snapshot.staff||[]).length!==1)throw Error('Signed-in inventory controller unavailable.');ctl.value=snapshot.staff[0].staffId;ctl.disabled=true}\",\"if(v2()){if((snapshot.staff||[]).length!==1&&snapshot.canCreateAdjustment===true)throw Error('Signed-in inventory controller unavailable.');ctl.value=snapshot.staff?.[0]?.staffId||'';ctl.disabled=true}\"],[\"function addLine(){\\n  if(saving)return;\",\"function addLine(){\\n  if(saving)return;\\n  if(snapshot?.canCreateAdjustment!==true){setStatus('Create permission is required for Stock Adjustment.','warn');return;}\"],[\"$('saveBtn').disabled=!snapshot||!totals.balanced||saving;\",\"$('saveBtn').disabled=snapshot?.canCreateAdjustment!==true||!totals.balanced||saving;\"],[\"async function save(){\\n  if(saving||!snapshot)return;\",\"async function save(){\\n  if(saving||!snapshot)return;\\n  if(snapshot.canCreateAdjustment!==true){setStatus('Create permission is required for Stock Adjustment.','warn');return;}\"],[\"$('saveBtn').disabled=!snapshot||!swapTotals().balanced;\",\"$('saveBtn').disabled=snapshot?.canCreateAdjustment!==true||!swapTotals().balanced;\"]],\"big-brother-stock-managemenet/adjustment-mobile.html\":[[\"adjustment.html?v=20270101-v2-price-consolidation\",\"adjustment.html?v=20270102-adjustment-permission\"]]}")
DASH='big-brother-dashboard/'
def patch_assets(read):
    updates={}
    for rel,pairs in PATCHES.items():
        source=read(rel)
        for old,new in pairs:
            # Resolve route origin from existing local/native stock URL, never escape to the web app.
            if 'https://angsokhey11-cloud.github.io/big-brother-stock-managemenet/adjustment-mobile.html' in new:
                origins=set(re.findall(r"((?:https?://[^'\"\s]+?/)?big-brother-stock-managemenet/)mobile\.html\?",source))
                if len(origins)!=1: raise RuntimeError(f'Unexpected stock route origin {rel}: {origins}')
                new=new.replace('https://angsokhey11-cloud.github.io/big-brother-stock-managemenet/',next(iter(origins)))
            if source.count(old)!=1: raise RuntimeError(f'Stock Adjustment anchor mismatch {rel}: {old[:130]}')
            source=source.replace(old,new,1)
        if rel.endswith('/supabase-dashboard-adapter-core-v1.3.js'):
            source,n=re.subn(r'(adjustment\.html\?embed=1&v=)[^\'\"\s]+',r'\g<1>20270102-adjustment-permission',source)
            if n!=1:raise RuntimeError('Unexpected desktop adjustment URL')
        updates[rel]=source
    for rel,pattern in [(DASH+'supabase-dashboard-adapter.js',r'(supabase-dashboard-adapter-core-v1\.3\.js\?v=)[^\'\"\s]+'),(DASH+'index.html',r'(supabase-dashboard-adapter\.js\?v=)[^\'\"\s]+')]:
        source=read(rel)
        source,n=re.subn(pattern,r'\g<1>20270102-adjustment-permission',source)
        if n!=1:raise RuntimeError(f'Unexpected desktop loader {rel}: {n}')
        updates[rel]=source
    for name in ('mobile.html','pwa-install.js','sw.js'):
        rel=DASH+name
        source=read(rel)
        changed=re.sub(r'bbui-[a-f0-9]{16}', 'bbui-98a0000000000001',source)
        # Only one shell version should exist in each baseline.
        if changed==source:raise RuntimeError('No native shell cache version: '+rel)
        updates[rel]=changed
    return updates

def apply(root):
    root=Path(root)
    for rel,source in patch_assets(lambda rel:(root/rel).read_text(encoding='utf-8')).items():
        (root/rel).write_text(source,encoding='utf-8')
