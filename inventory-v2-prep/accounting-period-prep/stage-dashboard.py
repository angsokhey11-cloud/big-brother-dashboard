#!/usr/bin/env python3
"""Stage only reviewed dashboard inputs. No GitHub push or deployment."""
import argparse, hashlib, shutil
from pathlib import Path

REVIEWED = {
 "index.html":"c18314b99fae07e64cd9e869ee18171bf98c6368",
 "desktop-admin-work-sections-v1.js":"f3b82ad6e765f587efeb74e5c7281d84e1cd6e78",
 "supabase-dashboard-adapter-core-v1.3.js":"93d889b5fd60b52389484ebc18d1f68a78f1ac27",
 "supabase-dashboard-adapter.js":"ab8ee73a074732a9b19a65f7f5231064e4892553",
 "mobile.js":"1bfa7d0fe600c443d94b69fec477fe820a6fcf80",
 "mobile-main-menu-stockcontrol-v5.js":"13e4c6b2c2b307a074338ee79c1a31d10e83fca5",
 "mobile.html":"85e3972e782013fad20705eaf29581945c66a1ac",
 "sw.js":"ba91b0742b4577ad63a9b246afd3fea76d954938",
}
TAG="20270101-accounting-period-candidate"
ROUTE="admin-accounting-periods"
URL="https://angsokhey11-cloud.github.io/big-brother-dashboard/accounting-periods.html?embed=1&v="+TAG
SVG='<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="5" width="18" height="16" rx="2"/><path d="M16 3v4M8 3v4M3 10h18m-12 5 2 2 4-4"/></svg>'
def blob(data):return hashlib.sha1(f"blob {len(data)}\0".encode()+data).hexdigest()
def once(s,a,b):
 if s.count(a)!=1:raise ValueError(f"Missing/ambiguous reviewed anchor {a!r}: {s.count(a)}")
 return s.replace(a,b,1)

def stage(base,out):
 sources={}
 for name,sha in REVIEWED.items():
  raw=(base/name).read_bytes()
  if blob(raw)!=sha:raise ValueError(f"Source changed: {name}; review before staging")
  sources[name]=raw.decode('utf-8')
 if out.exists() and any(out.iterdir()):raise ValueError('Use empty output directory')
 out.mkdir(parents=True,exist_ok=True)
 s=sources["index.html"]
 anchor='<button type="button" id="navAdminUserPermissions"'
 button='<button type="button" id="navAdminAccountingPeriods" onclick="loadWorkspace(\''+ROUTE+'\')">'+SVG+' Accounting Periods</button>\\n          '
 # In JS single-quoted source, the nested onclick apostrophes must be escaped.
 button=button.replace("loadWorkspace('","loadWorkspace(\\'").replace("')\"","\\')\"")
 s=once(s,anchor,button+anchor)
 s=once(s,'"admin-user-permissions": "https://angsokhey11-cloud.github.io/big-brother-admin-work/user-permissions.html?embed=1&v=1"',f'"{ROUTE}": "{URL}",\\n    "admin-user-permissions": "https://angsokhey11-cloud.github.io/big-brother-admin-work/user-permissions.html?embed=1&v=1"')
 s=once(s,"      moduleName === 'admin-user-permissions' ||","      moduleName === '"+ROUTE+"' ||\n      moduleName === 'admin-user-permissions' ||")
 s=once(s,"                   : moduleName === 'admin-user-permissions'","                   : moduleName === '"+ROUTE+"'\n                    ? 'navAdminAccountingPeriods'\n                   : moduleName === 'admin-user-permissions'")
 s=once(s,"'admin-system-activity','admin-notification-center','admin-telegram-manager']","'admin-system-activity','admin-notification-center','admin-telegram-manager','"+ROUTE+"']")
 s=once(s,'desktop-admin-work-sections-v1.js?v=20261204-serey1','desktop-admin-work-sections-v1.js?v='+TAG)
 s=once(s,'supabase-dashboard-adapter.js?v=20261210-tracker-parent1','supabase-dashboard-adapter.js?v='+TAG)
 sources["index.html"]=s
 sources["desktop-admin-work-sections-v1.js"]=once(sources["desktop-admin-work-sections-v1.js"],'"navAdminManagementControl","navAdminSystemActivity"]','"navAdminManagementControl","navAdminSystemActivity","navAdminAccountingPeriods"]')
 sources["supabase-dashboard-adapter.js"]=once(sources["supabase-dashboard-adapter.js"],'supabase-dashboard-adapter-core-v1.3.js?v=20261210-tracker-parent1','supabase-dashboard-adapter-core-v1.3.js?v='+TAG)
 sources["supabase-dashboard-adapter-core-v1.3.js"]=once(sources["supabase-dashboard-adapter-core-v1.3.js"],"'admin-user-permissions':{module:'admin_work',action:'view',adminOnly:true},",f"'{ROUTE}':{{module:'route.{ROUTE}',action:'view',adminOnly:true}},\n    'admin-user-permissions':{{module:'admin_work',action:'view',adminOnly:true}},")
 s=sources["mobile.js"]
 s=once(s,"  'admin-staff-request':{",f"  '{ROUTE}':{{tab:'more',icon:'{SVG}',label:'Accounting Periods',url:'{URL}'}},\n  'admin-staff-request':{{")
 s=once(s,"if(!ROUTES[route])return false;\n  if(isAdmin())return true;","if(!ROUTES[route])return false;\n  if(route==='"+ROUTE+"')return isAdmin();\n  if(isAdmin())return true;")
 sources["mobile.js"]=s
 s=sources["mobile-main-menu-stockcontrol-v5.js"]
 s=once(s," 'admin-user-permissions':['Admin Work'",f" '{ROUTE}':['Admin Work','{SVG}','Accounting Periods'],\n 'admin-user-permissions':['Admin Work'")
 s=once(s," 'admin-user-permissions':'https://",f" '{ROUTE}':'{URL}',\n 'admin-user-permissions':'https://")
 s=once(s,"function openDirect(route,push=true,forceLive=false){","function openDirect(route,push=true,forceLive=false){\n if(route==='"+ROUTE+"'&&(!window.BBMobileLiveRoutesV1?.url?.(route)||navigator.onLine===false||window.BBMobileOfflineWorkspaceV1?.canUseNetwork()===false))return false;")
 s=once(s,"const liveApproval=route==='admin-staff-request';","const liveApproval=route==='admin-staff-request'||route==='"+ROUTE+"';")
 s=once(s,"if(route!=='admin-staff-request'&&window.BBMobileOfflineModulesV1","if(route!=='admin-staff-request'&&route!=='"+ROUTE+"'&&window.BBMobileOfflineModulesV1")
 s=once(s,"if(route!=='admin-staff-request'&&route!=='physical-stock-control'","if(route!=='admin-staff-request'&&route!=='"+ROUTE+"'&&route!=='physical-stock-control'")
 # Render the requested Staff & Management section inside mobile Admin Work
 # with the same functional grouping as desktop, only for available routes.
 s=once(s,"const rs=routes.filter(r=>(META[r]?.[0]||'Other')===g);","const rs=routes.filter(r=>(META[r]?.[0]||'Other')===g);\n   const staff=['admin-staff-request','admin-request','admin-management-control','admin-system-activity','"+ROUTE+"'];\n   if(g==='Admin Work'){const selected=rs.filter(r=>staff.includes(r));if(selected.includes('"+ROUTE+"')){rs.splice(0,rs.length,...rs.filter(r=>!staff.includes(r)),...selected);}}")
 s=once(s,"return `<button type=\"button\" class=\"bb-dd-item\" data-bb-route=","return (g==='Admin Work'&&rs.includes('"+ROUTE+"')&&r===rs.find(x=>staff.includes(x))?'<div class=\"bb-period-subhead\">Staff &amp; Management</div>':'')+`<button type=\"button\" class=\"bb-dd-item\" data-bb-route=")
 s=once(s,".bb-dd-items{padding:4px 7px 7px}",".bb-period-subhead{padding:9px 7px 5px;font-size:10px;font-weight:800;color:#536b80}.bb-dd-items{padding:4px 7px 7px}")
 sources["mobile-main-menu-stockcontrol-v5.js"]=s
 sources["mobile.html"]=sources["mobile.html"].replace('mobile.js?v=20261228-inventory-v2-prep','mobile.js?v='+TAG).replace('mobile-main-menu-stockcontrol-v5.js?v=20261228-inventory-v2-prep','mobile-main-menu-stockcontrol-v5.js?v='+TAG)
 s=sources["sw.js"]
 s=once(s,"bb-mobile-shell-v215-inventory-v2-prep","bb-mobile-shell-v216-accounting-period-candidate")
 s=s.replace('mobile.js?v=20261228-inventory-v2-prep','mobile.js?v='+TAG).replace('mobile-main-menu-stockcontrol-v5.js?v=20261228-inventory-v2-prep','mobile-main-menu-stockcontrol-v5.js?v='+TAG)
 s=once(s,'data-bb-router-v4 src="mobile-main-menu-v3.js?v=20261228-inventory-v2-prep"','data-bb-main-menu-v4 src="mobile-main-menu-stockcontrol-v5.js?v='+TAG+'"')
 # Only static files allowed; no admin RPC or user data cache.
 s=once(s,"const MOBILE_FILES=new Set([","const MOBILE_FILES=new Set([\n  'accounting-periods.html','accounting-periods.js',")
 s=once(s,"const PRECACHE=[","const PRECACHE=[\n  './accounting-periods.html','./accounting-periods.js',")
 sources["sw.js"]=s
 for name,content in sources.items():(out/name).write_text(content)
 for name in ["accounting-periods.html","accounting-periods.js"]:shutil.copyfile(Path(__file__).parent/name,out/name)
 print(f"Staged {len(sources)+2} assets; no deployment.")
if __name__=="__main__":
 p=argparse.ArgumentParser();p.add_argument("base",type=Path);p.add_argument("out",type=Path);a=p.parse_args();stage(a.base,a.out)
