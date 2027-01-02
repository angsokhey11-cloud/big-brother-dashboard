const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const root=process.env.STOCK_ROOT||path.join(__dirname,'..');
const s=fs.readFileSync(path.join(root,'adjustment.html'),'utf8');
const start=s.indexOf("$('checkSwapPending').onclick=async()=>"),end=s.indexOf('function dateValid(',start);
assert(start>=0&&end>start);
async function scenario(response,expected,{changed=false,confirmed=true}={}){
 let pending={id:'STKADJ-1798855555555-TEST999',signature:JSON.stringify({locationCode:'PP-01',inventoryControllerStaffId:'SID-001'})};let removed=0,calls=0,status='',elements={};
 const ctx=vm.createContext({$:id=>elements[id]??=(id==='location'?{value:'PP-01'}:{}),snapshot:{canCreateAdjustment:true},saving:false,v2:()=>true,readPending:()=>pending,window:{confirm:()=>confirmed,BBStockAdapter:{rpc:async(name,args)=>{assert.equal(name,'bb_stock_resolve_swap_request');assert.equal(args.p_controller_id,'SID-001');assert.equal(args.p_location_code,'PP-01');calls++;if(changed)pending={id:'other'};if(response instanceof Error)throw response;return {...response,requestId:args.p_request_id}}}},localStorage:{removeItem:()=>{removed++;pending=null}},pendingKey:'key',lines:[1,2],selected:1,renderSelected(){},renderLines(){},loadSnapshot:async()=>{},pendingUi(){},setStatus:m=>status=m});
 vm.runInContext(s.slice(start,end),ctx);await elements.checkSwapPending.onclick();
 assert.equal(removed,expected==='saved'||expected==='cancelled'?1:0);
 assert.equal(ctx.lines.length,expected==='saved'?0:2);
 assert.equal(calls,confirmed?1:0);assert.equal(ctx.saving,false);
 if(expected==='cancelled')assert.match(status,/cancelled safely/);
}
(async()=>{await scenario({success:true,status:'saved',movementId:'STK-1'},'saved');await scenario({success:true,status:'cancelled'},'cancelled');await scenario(new Error('network'),'kept');await scenario({success:true,status:'unknown'},'kept');await scenario({success:true,status:'saved'},'kept');await scenario({success:true,status:'cancelled'},'kept',{changed:true});await scenario({},'kept',{confirmed:false});console.log('PASS safe swap recovery; preserve draft, receipt, network error and changed pending ID');})().catch(e=>{console.error(e);process.exit(1)});
