import fs from 'node:fs';import vm from 'node:vm';import assert from 'node:assert/strict';
const root=process.argv[2]+'/big-brother-report/';
const make=(v2)=>({periodLabel:'January 2027',generatedAt:'fixture',...(v2?{inventoryCostVersion:2,stockSettlementSection:{displayRoundingUSD:0},inventoryAdjustmentSection:{gainUSD:6,lossUSD:8,displayRoundingUSD:0}}:{}),
 statement:{totalSalesUSD:100,salesReturnsUSD:5,netSalesUSD:95,cogsUSD:4,grossProfitUSD:91,operatingExpenseUSD:10,incomeAfterOperatingExpenseUSD:81,
 stockSettlementGainUSD:1,stockSettlementLossUSD:2.4,stockSettlementNetUSD:-1.4,inventoryAdjustmentNetUSD:-2,operatingProfitUSD:77.6,netIncomeUSD:70.6,retainedEarningsUSD:69.6},salesLocations:[],expenseSections:[]});
for(const file of ['income-statement.html','income-statement-mobile.html']){
 const source=fs.readFileSync(root+file,'utf8');const script=source.slice(source.lastIndexOf('<script>')+8,source.lastIndexOf('</script>'));
 const els=new Map();const get=id=>{if(!els.has(id))els.set(id,{value:'2027-01',innerHTML:'',textContent:'',hidden:false,classList:{add(){},remove(){}},setAttribute(){}});return els.get(id)};
 let report=make(true);const money=v=>'$'+Number(v||0).toFixed(2),num=v=>Number(v)||0;const errors=[];
 const R={setupMonth(){},num,money,esc:v=>String(v??''),disable(){},loading(){},monthParts:()=>({year:2027,month:1}),rpc:async()=>report,status:(id,s,t)=>{if(t==='error')errors.push(s)}};
 const context={document:{getElementById:get},window:{BBReport:R},console,localStorage:{getItem:()=>JSON.stringify({access_token:'fixture',expires_at:9999999999})},fetch:async url=>({ok:true,status:200,text:async()=>JSON.stringify(url.includes('bb_current_access_profile')?{modules:[{moduleKey:'route.income-statement-report',canView:true}]}:report)}),history:{back(){}},Date,setTimeout,URL};
 await vm.runInNewContext(script,context);
 await new Promise(r=>setImmediate(r));
 const html=()=>file.includes('mobile')?get('statement').innerHTML:get('leftColumn').innerHTML;
 assert.match(html(),/Stock Settlement/);assert.match(html(),/Settlement Gain/);assert.match(html(),/Settlement Loss/);assert.match(html(),/\$-2\.40/);assert.match(html(),/\$-1\.40/);assert.match(html(),/Operating Profit/);
 assert.match(html(),/Inventory Adjustment/);assert.match(html(),/Count Gain/);assert.match(html(),/Count Loss/);assert.match(html(),/\$-8\.00/);assert.match(html(),/\$-2\.00/);assert.match(html(),/\$77\.60/);
 report=make(false);await get('loadBtn').onclick();await new Promise(r=>setImmediate(r));
 assert.doesNotMatch(html(),/Stock Settlement|Inventory Adjustment/);assert.deepEqual(errors,[]);
 console.log('PASS actual',file,'V2 inventory adjustment render + historical report restoration');
}
