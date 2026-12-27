import assert from 'node:assert/strict';
import '../frontend/stock-loan-patches/unified-cogs-ui.js';
const ui=globalThis.BBUnifiedCogs;
const report={inventoryCostVersion:2,totals:{totalSoldQtyGross:3,totalReturnQty:1,totalSoldQty:2,totalCOGSExactUSD:4}};
const loc={locationCode:'P',locationName:'Fixture <Warehouse>',totalSoldQtyGross:3,totalReturnQty:1,totalSoldQty:2,locationCOGSUSD:4,
 products:[{productCode:'A',productName:'Product <script>',totalSoldQtyGross:3,totalReturnQty:1,totalSoldQty:2,saleAverageCostUSD:2,totalCOGSUSD:4},
 {productCode:'B',productName:'Return only',totalSoldQtyGross:0,totalReturnQty:1,totalSoldQty:-1,saleAverageCostUSD:null,totalCOGSUSD:-2}]};
const rendered=ui.location(loc,0,true,true);
assert.match(rendered,/Gross Sold/);assert.match(rendered,/Returned/);assert.match(rendered,/Avg Sale Cost/);
assert.match(rendered,/Return only/);assert.match(rendered,/—/);assert.match(rendered,/\-\$2\.00/);
assert.match(rendered,/data-toggle-location="P"/);assert.match(rendered,/location-card collapsed/);
assert.match(rendered,/Fixture &lt;Warehouse&gt;/);assert.doesNotMatch(rendered,/<script>|Zero-Cost|Purchased/);
assert.match(ui.days([{date:'2027-01-03',totalSoldQtyGross:0,totalReturnQty:1,totalSoldQty:-1,dailyCOGSUSD:-2}],d=>d),/\-\$2\.00/);
assert.match(ui.days([],x=>x),/No daily COGS/);
const elements={};
for(const [id,small,span] of [
 ['sumPurchased','Purchased Sold Qty','Qty generating COGS'],['sumZero','Zero-Cost Sold Qty','COGS = $0'],
 ['sumTotal','Total Sold Qty','Purchased + Zero-Cost'],['sumCOGS','Daily COGS','Purchased stock only']]){
 const labels={small:{textContent:small},span:{textContent:span}};
 elements[id]={textContent:'0',labels,closest:()=>({querySelector:k=>labels[k]})};
}
const title={textContent:'Purchased inventory cost only'};
const doc={getElementById:id=>elements[id],querySelector:()=>title};
ui.summary(report,doc);
assert.equal(elements.sumPurchased.labels.small.textContent,'Gross Sold Qty');
assert.equal(elements.sumPurchased.textContent,'3');
assert.equal(elements.sumZero.labels.small.textContent,'Returned Qty');
assert.equal(elements.sumZero.textContent,'1');
assert.match(title.textContent,/Moving-average/);
ui.summary({version:'legacy'},doc);
assert.equal(elements.sumPurchased.labels.small.textContent,'Purchased Sold Qty');
assert.equal(elements.sumZero.labels.small.textContent,'Zero-Cost Sold Qty');
assert.equal(title.textContent,'Purchased inventory cost only');
console.log('PASS V2 COGS presentation: net/gross/return quantities, negative COGS, no fake average, safe labels, legacy restoration');
