// Unified report screens. Load after the adapter and before the existing page script.
// Pure read-only formatting, no permission or server-side cost calculations.
(function(root){
  'use strict';
  const isV2=r=>r?.inventoryCostVersion===2;
  const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const qty=v=>Number(v??0).toLocaleString('en-US',{maximumFractionDigits:6});
  const money=v=>Number(v??0).toLocaleString('en-US',{style:'currency',currency:'USD'});
  const cost=v=>v==null?'—':Number(v).toLocaleString('en-US',{style:'currency',currency:'USD',minimumFractionDigits:2,maximumFractionDigits:6});
  const exactMoney=v=>'<span title="'+esc(cost(v))+'">'+esc(money(v))+'</span>';
  const originals=new WeakMap();
  function caption(el,on,replacement){
    if(!el)return;
    if(!originals.has(el))originals.set(el,el.textContent);
    el.textContent=on?replacement:originals.get(el);
  }
  function summary(report,doc=document){
    const on=isV2(report), get=id=>doc.getElementById(id);
    const row=(id,label,note)=>{
      const stat=get(id)?.closest('.stat');
      caption(stat?.querySelector('small'),on,label);
      caption(stat?.querySelector('span'),on,note);
    };
    row('sumPurchased','Gross Sold Qty','Before sales reversals');
    row('sumZero','Returned Qty','Sales reversals');
    row('sumTotal','Net Sold Qty','Gross sold less returns');
    const cogs=get('sumCOGS')?.closest('.stat')?.querySelector('span');
    if(cogs?.id!=='periodLabel')caption(cogs,on,'Posted moving-average cost');
    caption(doc.querySelector('.subtitle, .mobile-head>div>span'),on,'Moving-average cost · Signed sale and reversal postings');
    if(!on)return;
    const t=report.totals||{};
    get('sumPurchased').textContent=qty(t.totalSoldQtyGross);
    get('sumZero').textContent=qty(t.totalReturnQty);
    get('sumTotal').textContent=qty(t.totalSoldQty);
    const meta=get('grandMeta');
    if(meta)meta.textContent=qty(t.totalSoldQty)+' net units · Posted moving-average cost · Totals before display rounding';
  }
  function location(l,index=0,mobile=false,collapsed=false){
    const k=esc(l.locationCode||String(index)), ps=Array.isArray(l.products)?l.products:[];
    const head='<div class="location-title"><strong>'+esc(l.locationName||l.locationCode)+'</strong></div>';
    const toggle=mobile?'<button type="button" class="location-toggle" aria-label="Toggle location" data-toggle-location="'+k+'">⌄</button>':'';
    return '<section class="location-card'+(collapsed?' collapsed':'')+'" data-location-key="'+k+'"><header class="location-head">'+head+
      '<div class="location-actions"><div class="location-cogs"><small>Location COGS</small><strong>'+exactMoney(l.locationCOGSUSD)+'</strong></div>'+toggle+'</div></header>'+
      '<div class="location-body"><div class="location-totals location-stats">'+
      [['Gross Sold',l.totalSoldQtyGross],['Returned',l.totalReturnQty],['Net Sold',l.totalSoldQty]].map(([label,value])=>'<div class="location-total location-stat"><small>'+label+'</small><strong>'+qty(value)+'</strong></div>').join('')+
      '</div><div class="table-wrap product-table-wrap"><table class="product-table" style="min-width:560px"><thead><tr><th>Product / SKU</th><th>Gross</th><th>Returned</th><th>Net</th><th>Avg Sale Cost</th><th>COGS</th></tr></thead><tbody>'+
      ps.map(p=>'<tr><td class="product-cell"><strong>'+esc(p.productName||p.productCode)+'</strong><div>'+esc(p.productCode||p.sku)+(p.unit?' · '+esc(p.unit):'')+'</div></td>'+
        '<td class="num">'+qty(p.totalSoldQtyGross)+'</td><td class="num">'+qty(p.totalReturnQty)+'</td><td class="num">'+qty(p.totalSoldQty)+'</td>'+
        '<td class="num">'+esc(cost(p.saleAverageCostUSD))+'</td><td class="num cogs">'+exactMoney(p.totalCOGSUSD)+'</td></tr>').join('')+
      '</tbody></table></div></div></section>';
  }
  function days(rows,visibleDate){
    if(!Array.isArray(rows)||!rows.length)return '<div class="empty">No daily COGS activity for this month.</div>';
    return '<div class="table-wrap" style="grid-column:1/-1;overflow:auto"><table class="daily-table"><thead><tr><th>Date</th><th>Gross Sold</th><th>Returned</th><th>Net Sold</th><th>Daily COGS</th></tr></thead><tbody>'+
      rows.map(d=>'<tr><td>'+esc(visibleDate(d.date))+'</td><td>'+qty(d.totalSoldQtyGross)+'</td><td>'+qty(d.totalReturnQty)+'</td><td>'+qty(d.totalSoldQty)+'</td><td>'+exactMoney(d.dailyCOGSUSD)+'</td></tr>').join('')+
      '</tbody></table><small>Monthly total is calculated before display rounding.</small></div>';
  }
  root.BBUnifiedCogs=Object.freeze({isV2,summary,location,days});
})(globalThis);
