import fs from 'node:fs';import vm from 'node:vm';import assert from 'node:assert/strict';
const root=process.argv[2]+'/big-brother-cogs/';
const helper=fs.readFileSync(root+'unified-cogs-ui.js','utf8');
function make(v2){
 const qty={totalSoldQtyGross:3,totalReturnQty:1,totalSoldQty:2,...(!v2?{purchasedSoldQty:2,zeroCostSoldQty:0,purchasedUnitCost:2}:{} )};
 return {success:true,version:v2?'UNIFIED-V2':'LEGACY',...(v2?{inventoryCostVersion:2}:{}),periodLabel:'January 2027',reportDate:'2027-01-03',locationCount:1,dataQuality:{hasIssues:false},
 totals:{...qty,dailyCOGSUSD:4,totalMonthlyCOGSUSD:4},
 dailyTotals:[{date:'2027-01-03',...qty,dailyCOGSUSD:4}],
 locations:[{locationCode:'P',locationName:'Fixture',...qty,locationCOGSUSD:4,products:[{productCode:'A',productName:'Product A',...qty,saleAverageCostUSD:2,totalCOGSUSD:4,costStatus:'OK'}]}]};
}
const fake=(id)=>({value:id==='search'?'':'2027-01',innerHTML:'',textContent:'',style:{},hidden:false,disabled:false,className:'',
 classList:{add(){},remove(){},toggle(){}},setAttribute(){},addEventListener(ev,fn){this['on'+ev]=fn},querySelectorAll(){return []}});
for(const file of ['daily.html','monthly.html','mobile-daily.html','mobile-monthly.html']){
 const source=fs.readFileSync(root+file,'utf8');const script=source.slice(source.lastIndexOf('<script>')+8,source.lastIndexOf('</script>'));
 const els=new Map();const get=id=>{if(!els.has(id))els.set(id,fake(id));return els.get(id)};
 for(const [id,small,span] of [['sumPurchased','Purchased Sold Qty','Qty generating COGS'],['sumZero','Zero-Cost Sold Qty','COGS = $0'],['sumTotal','Total Sold Qty','Purchased + Zero-Cost'],['sumCOGS','COGS','Purchased stock only']]){
  const labels={small:{textContent:small},span:{textContent:span}};
  get(id).labels=labels;get(id).closest=()=>({querySelector:k=>labels[k]});
 }
 let report=make(true), title={textContent:'Purchased inventory cost only'},errors=[];
 const context={document:{getElementById:get,querySelector:()=>title,body:fake('body')},
  window:{BBCogsAdapter:{dailyReport:async()=>report,monthlyReport:async()=>report}},location:{search:''},URLSearchParams,
  console:{error:e=>errors.push(e)},Intl,Date};
 vm.createContext(context);vm.runInContext(helper,context);await vm.runInContext(script,context);
 await new Promise(r=>setImmediate(r));
 assert.deepEqual(errors,[],file);
 assert.match(get('content').innerHTML,/Avg Sale Cost/);assert.match(get('content').innerHTML,/Returned/);assert.doesNotMatch(get('content').innerHTML,/Zero-Cost|Purchased Sold/);
 assert.equal(get('sumPurchased').textContent,'3');assert.equal(get('sumZero').textContent,'1');assert.match(title.textContent,/Moving-average/);
 if(file.includes('monthly'))assert.match(get('dailyTotals').innerHTML,/Gross Sold/);
 report=make(false);await get('refreshBtn').onclick();await new Promise(r=>setImmediate(r));
 assert.deepEqual(errors,[],file);assert.match(get('content').innerHTML,/Zero-Cost/);
 assert.equal(get('sumPurchased').labels.small.textContent,'Purchased Sold Qty');assert.equal(get('sumZero').labels.small.textContent,'Zero-Cost Sold Qty');
 if(file.includes('monthly'))assert.match(get('dailyTotals').innerHTML,/Zero-Cost/);
 console.log('PASS actual',file,'V2 and historical rendering');
}
