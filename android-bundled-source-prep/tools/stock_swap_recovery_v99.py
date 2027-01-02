"""Apply only the reviewed stock recovery fix and loader revisions."""
import json
from pathlib import Path
PATCHES=json.loads("{\"big-brother-stock-managemenet/adjustment.html\":[[\"$('checkSwapPending').onclick=async()=>{if(saving||!v2())return;try{const p=readPending();if(!p)return;const d=await window.BBStockAdapter.rpc('bb_stock_movement_by_request_id',{p_request_id:p.id});if(d?.found&&d.movementId){localStorage.removeItem(pendingKey);pendingUi();clearPreview();await loadSnapshot($('location').value);setStatus('Previous Stock Swap '+d.movementId+' confirmed.','ok')}else setStatus('No confirmed swap found. Retry with the original selections only.','warn')}catch(e){setStatus(e.message||String(e),'error')}};\\n\",\"$('checkSwapPending').onclick=async()=>{\\n  if(saving||!v2()||snapshot?.canCreateAdjustment!==true)return;\\n  let p,body;\\n  try{p=readPending();if(!p)return;body=JSON.parse(p.signature);if(!body.locationCode||!body.inventoryControllerStaffId)throw Error('Previous request details are missing; contact an administrator.');}\\n  catch(e){setStatus(e.message||String(e),'error');return}\\n  if(!window.confirm('Resolve previous Stock Swap? If already saved, its receipt will be confirmed. If not saved, the old request will be cancelled so you can continue safely.'))return;\\n  saving=true;$('checkSwapPending').disabled=true;$('saveBtn').disabled=true;$('refreshBtn').disabled=true;$('location').disabled=true;\\n  try{\\n    const d=await window.BBStockAdapter.rpc('bb_stock_resolve_swap_request',{p_request_id:p.id,p_location_code:body.locationCode,p_controller_id:body.inventoryControllerStaffId});\\n    if(d?.success!==true||d.requestId!==p.id||!['saved','cancelled'].includes(d.status)||(d.status==='saved'&&!d.movementId))throw Error('Previous swap status is uncertain. Do not submit a new swap.');\\n    if(readPending()?.id!==p.id)throw Error('Previous request changed in another window. Check again.');\\n    localStorage.removeItem(pendingKey);\\n    if(d.status==='saved'){\\n      lines=[];selected=null;$('productSearch').value='';$('adjustQty').value='';renderSelected();renderLines();\\n      await loadSnapshot($('location').value);setStatus('Previous Stock Swap '+d.movementId+' confirmed. Review current stock before making another swap.','ok');\\n    }else{\\n      await loadSnapshot($('location').value);\\n      setStatus('Previous unsaved swap cancelled safely. Review your current preview and save when ready.','ok');\\n    }\\n  }catch(e){setStatus(e.message||String(e),'error')}\\n  finally{saving=false;$('checkSwapPending').disabled=false;$('refreshBtn').disabled=false;$('location').disabled=false;pendingUi();renderLines()}\\n};\\n\"],[\"Check previous swap</button>\",\"Resolve previous swap</button>\"],[\"Previous swap is unresolved. Restore the same selections and retry; do not submit a second swap.\",\"Previous swap is unresolved. Click Resolve previous swap to check or safely cancel it before saving this draft.\"]],\"big-brother-stock-managemenet/adjustment-mobile.html\":[[\"adjustment.html?v=20270102-adjustment-permission\",\"adjustment.html?v=20270102-swap-recovery\"],[\"body.bb-adjust-mobile .save-actions .btn{\",\"body.bb-adjust-mobile #checkSwapPending:not([hidden]){grid-column:1/-1!important}\\nbody.bb-adjust-mobile .save-actions .btn{\"]]}")
DASH='big-brother-dashboard/'
def patch_assets(read):
    updates={}
    for rel,pairs in PATCHES.items():
        source=read(rel)
        for old,new in pairs:
            if source.count(old)!=1:raise RuntimeError(f'Stock recovery anchor mismatch {rel}: {old[:120]}')
            source=source.replace(old,new,1)
        updates[rel]=source
    for name in ('mobile.js','mobile-main-menu-v3.js','mobile-main-menu-stockcontrol-v5.js','supabase-dashboard-adapter-core-v1.3.js','supabase-dashboard-adapter.js','index.html'):
        rel=DASH+name
        source=read(rel)
        if '20270102-adjustment-permission' not in source:raise RuntimeError('Missing adjustment route revision: '+rel)
        updates[rel]=source.replace('20270102-adjustment-permission','20270102-swap-recovery')
    for name in ('mobile.html','pwa-install.js','sw.js'):
        rel=DASH+name
        source=read(rel)
        if 'bbui-98a0000000000001' not in source:raise RuntimeError('Missing shell revision: '+rel)
        updates[rel]=source.replace('bbui-98a0000000000001','bbui-99a0000000000001')
    return updates
def apply(root):
    root=Path(root)
    for rel,source in patch_assets(lambda rel:(root/rel).read_text(encoding='utf-8')).items():
        (root/rel).write_text(source,encoding='utf-8')
