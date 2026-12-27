/* BIG BROTHER Mobile Function Icons V1
 * Lightweight, offline-safe SVG icon system. No emoji fonts, external
 * icon CDNs, scripts or network calls. Appearance only: no routing changes.
 */
(function(){
  'use strict';

  const shapes={
    'receipt':'<path d="M4 3h16v18l-4-2-4 2-4-2-4 2V3Z"/><path d="M8 8h8M8 12h8M8 16h4"/>',
    'file-text':'<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8Z"/><path d="M14 2v6h6M8 13h8M8 17h8"/>',
    'file-plus':'<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8Z"/><path d="M14 2v6h6M12 12v7M8.5 15.5h7"/>',
    'history':'<path d="M3 12a9 9 0 1 0 3-6.7L3 8"/><path d="M3 3v5h5M12 7v5l3.5 2"/>',
    'users':'<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87M16 3.13a4 4 0 0 1 0 7.75"/>',
    'user-plus':'<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M19 8v6m-3-3h6"/>',
    'map-pin':'<path d="M20 10c0 5-8 12-8 12S4 15 4 10a8 8 0 1 1 16 0Z"/><circle cx="12" cy="10" r="2.5"/>',
    'truck':'<path d="M3 5h11v12H3zM14 9h4l3 4v4h-7"/><circle cx="7.5" cy="18" r="2"/><circle cx="17.5" cy="18" r="2"/>',
    'package':'<path d="m12 2 9 5-9 5-9-5 9-5ZM3 7v10l9 5 9-5V7M12 12v10M7.5 4.5l9 5"/>',
    'packages':'<path d="m12 2 7 4-7 4-7-4 7-4ZM5 6v8l7 4 7-4V6M12 10v8M3 17l9 5 9-5"/>',
    'warehouse':'<path d="M3 22V8l9-5 9 5v14M3 11h18M8 22v-7h8v7M10 18h4"/>',
     'arrow-down-to-line':'<path d="M12 3v12m-5-5 5 5 5-5M5 21h14"/>',
    'arrow-up-from-line':'<path d="M12 21V9m-5 5 5-5 5 5M5 3h14"/>',
    'arrow-left-right':'<path d="M8 3 4 7l4 4M4 7h15M16 13l4 4-4 4M20 17H5"/>',
    'rotate-ccw':'<path d="M3 11a9 9 0 1 1 2.5 6.3M3 3v8h8"/>',
    'circle-check':'<circle cx="12" cy="12" r="9"/><path d="m8 12 2.8 2.8L16.5 9"/>',
    'clipboard-list':'<rect x="5" y="4" width="14" height="18" rx="2"/><rect x="9" y="2" width="6" height="4" rx="1"/><path d="M9 11h6M9 15h6M9 19h4"/>',
    'clipboard-check':'<rect x="5" y="4" width="14" height="18" rx="2"/><rect x="9" y="2" width="6" height="4" rx="1"/><path d="m9 14 2 2 4-5"/>',
    'calculator':'<rect x="4" y="2" width="16" height="20" rx="2"/><path d="M8 6h8M8 11h2m4 0h2M8 15h2m4 0h2M8 19h2m4 0h2"/>',
    'chart-column':'<path d="M3 3v18h18M7 17v-5h3v5M12 17V9h3v8M17 17V5h3v12"/>',
    'chart-line':'<path d="M3 3v18h18M6 16l4-5 4 2 5-7"/>',
    'wallet':'<rect x="3" y="6" width="18" height="15" rx="2"/><path d="M3 10h18M7 6V4a2 2 0 0 1 2-2h10v4M16 15h2"/>',
    'banknote':'<rect x="2" y="5" width="20" height="14" rx="2"/><circle cx="12" cy="12" r="3"/><path d="M6 9h.01M18 15h.01"/>',
    'credit-card':'<rect x="2" y="5" width="20" height="14" rx="2"/><path d="M2 10h20M6 15h4"/>',
    'scan-line':'<path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M3 12h18"/>',
    'alert-triangle':'<path d="m12 3 10 17H2L12 3Z"/><path d="M12 9v5m0 3h.01"/>',
    'bell':'<path d="M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9M10 21h4"/>',
    'shopping-cart':'<circle cx="9" cy="21" r="1"/><circle cx="20" cy="21" r="1"/><path d="M2 3h2l3 13h13l2-9H5"/>',
    'clock':'<circle cx="12" cy="12" r="9"/><path d="M12 7v6l4 2"/>',
    'calendar':'<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M7 3v4m10-4v4M3 10h18M8 14h3m2 0h3M8 17h3"/>',
    'book-open':'<path d="M12 7a9 9 0 0 0-9-2v14a9 9 0 0 1 9 2 9 9 0 0 1 9-2V5a9 9 0 0 0-9 2ZM12 7v14"/>',
    'archive':'<rect x="3" y="4" width="18" height="5" rx="1"/><path d="M5 9v11h14V9M10 13h4"/>',
    'list-filter':'<path d="M4 6h16M7 11h10M10 16h4"/>',
    'search':'<circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 5 5"/>',
    'tag':'<path d="M2 10V3h7l12 12-6 6L3 9Z"/><circle cx="6.5" cy="6.5" r="1"/>',
    'building':'<rect x="4" y="3" width="16" height="18" rx="1"/><path d="M8 7h2m4 0h2M8 11h2m4 0h2M8 15h2m4 0h2M10 21v-3h4v3"/>',
    'settings':'<circle cx="12" cy="12" r="3"/><path d="M10 2h4l.8 2.8 2 .9 2.6-1.3 2.5 3.4-2 2.1v2.3l2 2.1-2.5 3.4-2.6-1.3-2 .9L14 22h-4l-.8-2.8-2-.9-2.6 1.3-2.5-3.4 2-2.1v-2.3l-2-2.1 2.5-3.4 2.6 1.3 2-.9L10 2Z"/>',
    'shield-check':'<path d="m12 2 9 4v6c0 6-4.3 9-9 10-4.7-1-9-4-9-10V6l9-4Z"/><path d="m8 12 3 3 5-6"/>',
    'home':'<path d="m3 10 9-7 9 7M5 9v12h14V9M9 21v-8h6v8"/>',
    'menu':'<path d="M4 6h16M4 12h16M4 18h16"/>',
    'plus':'<path d="M12 5v14M5 12h14"/>',
    'layers':'<path d="m12 2 9 6-9 6-9-6 9-6ZM3 12l9 6 9-6M3 16l9 6 9-6"/>',
    'upload':'<path d="M12 16V3M7 8l5-5 5 5M4 17v4h16v-4"/>',
    'database':'<ellipse cx="12" cy="5" rx="9" ry="3"/><path d="M3 5v14c0 1.7 4 3 9 3s9-1.3 9-3V5M3 12c0 1.7 4 3 9 3s9-1.3 9-3"/>',
    'file-box':'<path d="M14 2H5a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V9l-7-7ZM14 2v7h7M7 14h10M7 18h6"/>',
    'circle-dollar':'<circle cx="12" cy="12" r="9"/><path d="M15 8c-1.2-1-5-1.2-6.3.5-1.7 2.4 2 3.2 3.3 3.5 2.2.5 4 1.1 3 3.5-1 2-4.7 2.5-7 .5M12 5v14"/>',
    /* Receivable: one pending record going into a collection tray. */
    'receivable-one':'<rect x="3" y="3" width="12" height="8" rx="1.6"/><path d="M6 6h6M6 8.5h3M18 5v6m-2-2 2 2 2-2M4 15h16l1 5H3l1-5ZM10 17.5h4"/>',
    /* All receivables: stacked records with a single organized tray. */
    'receivable-all':'<path d="M6 2h11v7M4 5h11v8H4zM7 8h5M7 10.5h3M18 9v5m-2-2 2 2 2-2M3 16h18v5H3zM10 18.5h4"/>',
    /* Collection: a single coin received into an open hand. */
    'collection-hand':'<circle cx="15.5" cy="5" r="3"/><path d="M15.5 3.5v3m-1.3-2.2h2.3M3 14h3l2.2-1.8c.6-.5 1.2-.7 2-.7h4.4c1.1 0 1.8.6 1.8 1.5s-.7 1.5-1.8 1.5H12M3 19h3l3.7 2h6c.8 0 1.6-.3 2.1-.8L21 17c1.1-1.2-.7-3.1-2-2l-3 2"/>',
    /* Daily collection: a coin deposited into a cash box. */
    'collection-daily':'<circle cx="12" cy="5" r="3"/><path d="M12 3.5v3m-1.3-2.2h2.3M12 9v2m-2-2 2 2 2-2M4 14h16v7H4zM3 14l2-3h14l2 3M9 17.5h6"/>'
  };

  const routeIcons={
    'physical-stock-control':'clipboard-list',
    'invoice':'file-plus','history':'history','sale-return':'rotate-ccw','reversal-history':'history',
    'payment-history':'credit-card','daily-sale-summary':'chart-column','daily-cash-collection':'collection-daily',
    'real-invoice':'scan-line','ar-all':'receivable-all','ar-your':'receivable-one',
    'ar-payment-history':'credit-card','ar-daily-receivable-cash':'banknote',
    'sales-support-calculator':'calculator','sales-support-request-delivery':'truck',
    'sales-support-your-customer':'users','sales-support-add-customer':'user-plus',
    'sales-support-customer-map':'map-pin','sales-support-your-stock':'packages',
    'sales-support-batch-selling-tracker':'search','sales-support-your-collection':'collection-hand',
    'sales-support-your-invoices':'receipt','sales-support-your-receivable':'receivable-one',
    'sales-support-successful-delivery':'circle-check',
    'stock-control-allocation':'packages','stock-control-batch-transfer':'arrow-left-right',
    'stock-control-back-sale':'rotate-ccw','stock-keyin':'package','stock-damaged':'alert-triangle',
    'stock-damaged-report':'clipboard-list','stock-damaged-cleared':'circle-check',
    'stock-damaged-accounting':'calculator','stock-report':'warehouse','batch-report':'layers',
    'closed-batch':'archive','stock-transactions':'arrow-left-right',
    'stock-pending-borrow':'clipboard-list','stock-alerts':'bell',
    'monthly-sales-report':'chart-line','income-statement-report':'chart-column',
    'purchase-order-report':'receipt','cogs-daily':'tag','cogs-monthly':'chart-column',
    'expense-monthly-report':'chart-line','purchase-create':'shopping-cart',
    'purchase-history':'history','purchase-payable':'wallet','purchase-payment-history':'credit-card',
    'expense-add':'circle-dollar','expense-accrued':'clock','expense-history':'history',
    'daily-cash':'wallet','customers-add':'user-plus','customers-map':'map-pin',
    'customers-details':'users','clients-add':'building','clients-details':'building',
    'products-add':'plus','products-details':'package','master-expense-categories':'tag',
    'master-audit-center':'shield-check','staff-relation':'users',
    'admin-pending-receivable':'clipboard-check','admin-pending-daily-cash':'banknote',
    'admin-pending-deposit':'wallet','admin-deposit-history':'history',
    'admin-staff-request':'clipboard-list','admin-request':'clipboard-check',
    'admin-user-permissions':'shield-check','notification-center':'bell'
  };

  const groupIcons={
    'Sales Support':'clipboard-check','Sales':'receipt','Receivable':'wallet',
    'Stock Control':'packages','Stock':'warehouse','Reports':'chart-column',
    'Purchase':'shopping-cart','Expenses':'circle-dollar',
    'Master Data':'database','Admin Work':'shield-check','Company':'settings',
    'Other':'layers'
  };

  function tone(route){
    if(/^(ar-|real-invoice|sales-support-your-receivable|sales-support-your-collection)/.test(route))return 'teal';
    if(/^(stock-|batch-|closed-batch|cogs-|sales-support-your-stock)/.test(route))return 'indigo';
    if(/^(expense-|income-|monthly-|purchase-order-report|daily-sale-summary)/.test(route))return 'violet';
    if(/^(purchase-|clients-|products-|customers-|master-)/.test(route))return 'cyan';
    if(/^(admin-|notification-|stock-alerts)/.test(route))return 'amber';
    return 'blue';
  }
  function svg(icon,theme){
    const body=shapes[icon]||shapes['layers'];
    const safeTheme=/^(blue|teal|indigo|violet|cyan|amber)$/.test(theme)?theme:'blue';
    return '<svg class="bb-function-svg bb-ficon-'+safeTheme+'" width="24" height="24" '+
      'viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.85" '+
      'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false">'+body+'</svg>';
  }
  function forRoute(route){
    const key=String(route||'');
    const icon=routeIcons[key]||(
      /invoice|receipt/i.test(key)?'receipt':
      /customer|staff|user/i.test(key)?'users':
      /stock|batch|transfer/i.test(key)?'package':
      /payment|bank/i.test(key)?'credit-card':
      /report|summary/i.test(key)?'chart-column':'layers'
    );
    return svg(icon,tone(key));
  }
  function forGroup(group){
    const key=String(group||'');
    const colors={
      'Receivable':'teal','Stock':'indigo','Stock Control':'indigo',
      'Reports':'violet','Purchase':'cyan','Expenses':'violet',
      'Admin Work':'amber','Company':'amber'
    };
    return svg(groupIcons[key]||'layers',colors[key]||'blue');
  }
  function named(icon){return svg(icon,'blue')}

  const style=document.createElement('style');
  style.id='bbMobileFunctionIconsStyle';
  style.textContent=
    '.bb-function-svg{display:inline-block;vertical-align:middle;flex:none;'+
      'width:24px;height:24px;pointer-events:none;stroke:currentColor}'+
    '.bb-ficon-blue{color:#1267b0}.bb-ficon-teal{color:#087f82}'+
    '.bb-ficon-indigo{color:#4f56ad}.bb-ficon-violet{color:#7a50b5}'+
    '.bb-ficon-cyan{color:#007aa2}.bb-ficon-amber{color:#b66f24}'+
    '#quickActions .quick-icon .bb-function-svg{width:25px;height:25px}'+
    '#menuGrid .menu-card b .bb-function-svg{width:27px;height:27px}'+
    '.bb-picker-icon .bb-function-svg{width:20px;height:20px}'+
    '.bb-dd-icon .bb-function-svg{width:19px;height:19px}'+
    '.bb-dd-left b .bb-function-svg{width:18px;height:18px}'+
    '.bottom-nav .nav-btn b .bb-function-svg{width:21px;height:21px}'+
    '.bb-function-svg *{vector-effect:non-scaling-stroke}';
  (document.head||document.documentElement).appendChild(style);

  window.BBMobileFunctionIconsV1=Object.freeze({
    route:forRoute,group:forGroup,named:named,
    routeNames:Object.freeze(Object.keys(routeIcons))
  });
  const movementIcons=Object.freeze({PURCHASE:'shopping-cart',RECEIVE_FROM_CLIENT:'package',CUSTOMER_BORROW:'users',BACK_SALE:'rotate-ccw',DAMAGE_EXCHANGE_RECEIVE:'packages',BATCH_STOCK:'truck',CUSTOMER_BORROW_CLEAR:'clipboard-check',STOCK_DAMAGE:'alert-triangle',STAFF_ALLOWANCE:'users',DAMAGE_CLEAR:'archive'});
  const plain=text=>String(text||'').replace(/^\s*(?:[\p{Extended_Pictographic}\uFE0F]|↪|↩|↻)+\s*/u,'');
  const movementIcon=type=>movementIcons[type]||'layers';
  function label(el,text,glyph){
    if(!el)return;
    text=plain(text);
    if(el.textContent.trim()===text.trim()&&el.dataset.sfGlyph===glyph&&el.querySelector('svg'))return;
    const icon=document.createElement('span');icon.className='sf-icon';icon.innerHTML=named(glyph);
    el.replaceChildren(icon,document.createTextNode(' '+text));
    el.dataset.sfGlyph=glyph;
  }
  window.BBStockFlowPresentation=Object.freeze({plain,movementIcon,label});

})();

(()=>{
'use strict';
const el=id=>document.getElementById(id), rpc=window.BBStockAdapter.rpc;
const node=(tag,text,cls)=>{const n=document.createElement(tag);if(text!=null)n.textContent=text;if(cls)n.className=cls;return n};
const button=(label,fn)=>{const b=node('button',label,'sf-btn');b.type='button';b.onclick=fn;return b};
const warn=e=>setStatus(e.message||String(e),'error');
document.title='BIG BROTHER — Stock-Flow';
const style=node('style',`
.sf-btn[hidden],.topbar .subtitle,.bb-carry-item label[hidden]{display:none!important}
.sf-icon svg{width:18px!important;height:18px!important}
body #refreshBtn#refreshBtn:has(.sf-icon)::after{content:none!important}
#refreshBtn .sf-icon{margin:0}

.sf-btn{border:1px solid #bfd2e4;background:#f5faff;color:#154578;border-radius:7px;padding:8px 11px;font:600 12px system-ui;cursor:pointer}
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table{display:table!important;border-spacing:0!important;border-collapse:separate!important;min-width:max-content!important;width:100%!important}
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table thead{display:table-header-group!important}:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tbody{display:table-row-group!important;counter-reset:sf}
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr{display:table-row!important;counter-increment:sf;background:white!important}
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>td,:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>th{display:table-cell!important;width:auto!important;vertical-align:middle!important;white-space:nowrap!important;border:0!important;border-bottom:1px solid #dae4ed!important;padding:8px!important;text-align:left;font-size:12px!important}
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table td:before{display:none!important}:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>td:first-child:not(.empty):before{content:counter(sf) "."!important;display:inline-block!important;color:#577494!important;margin-right:7px!important;min-width:19px!important;width:auto!important;position:static!important}
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>th:first-child:before{content:"No.   ";white-space:pre}
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>:first-child{position:sticky!important;left:0;z-index:2;background:#fff!important;max-width:clamp(145px,32vw,320px);white-space:normal!important;box-shadow:1px 0 #dfebf5}
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>th{background:#edf4fb!important;color:#174573!important;font-weight:700!important}
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table input,:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table select,.sf-dates input,.sf-dates select{height:36px!important;min-height:36px!important;max-width:155px!important;border:1px solid #c6d7e4;border-radius:6px;padding:4px!important;font-size:13px!important}
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table .bb-bs-line-number,:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table .bb-mobile-product-code,:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table .sf-hide,#damageRecoveryDocumentNo,.field:has(#damageRecoveryDocumentNo),.field:has(input[value="Automatic on Save"]),#damageRecoveryMessage,#damageClearanceTypeHelp,#existingBatchFields .helper,#damageFields>.helper,#bb-reported-damage-receiving[hidden],#bbMobileZeroQtyWrap[hidden],#bbMobilePurchasedQtyWrap[hidden]{display:none!important}
.sf-batch #existingBatchFields .field:not(:has(#batchSelect)){display:none!important}
#bb-reported-damage-receiving>div>strong,#bb-reported-damage-receiving>div>p{display:none!important}
#bb-reported-damage-receiving>div{background:white!important;padding:4px!important;border:0!important}
.sf-dates>div{display:flex;gap:5px;align-items:center;margin:2px 0}.sf-dates input[type=number]{width:70px!important}
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-scroll{display:block!important;overflow-x:auto!important;max-width:100%!important;min-width:0}
.sf-icon{width:18px;height:18px;vertical-align:middle;display:inline-block;margin-right:5px}
.sf-summary{cursor:pointer;color:#164777;font-weight:700;padding:8px}
.bb-work-card #newBatchFields>.grid{display:grid!important;grid-template-columns:repeat(auto-fit,minmax(min(100%,195px),1fr))!important;gap:10px!important}
@media(max-width:540px){.bb-work-card #newBatchFields>.grid{grid-template-columns:repeat(2,minmax(0,1fr))!important}:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>:first-child{max-width:140px!important}:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table input,:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table select{min-height:40px!important}}
/* Keep the purchase picker usable at narrow widths and give quantities priority. */
@media(max-width:799px){
 #bbPurchaseAddPicker>div:has(#bbPurchaseProductSelect){display:grid!important;grid-template-columns:repeat(2,minmax(0,1fr))!important;gap:7px!important}
 #bbPurchaseAddPicker#bbPurchaseAddPicker #bbPurchaseProductSelect{grid-column:1/-1!important;min-width:0!important;width:100%!important;max-width:none!important;height:40px!important;border:1px solid #c6d7e4;border-radius:6px;background:white;padding:6px 9px!important;font-size:12px!important}
 #bbPurchaseAddPicker#bbPurchaseAddPicker button{width:100%!important;min-width:0!important;height:34px!important;min-height:34px!important;padding:4px!important;font-size:11.5px!important;background:#245fae!important;color:white!important;border-radius:7px!important}
 #bbPurchaseAddPicker>label{font-size:12px!important}
 :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>:is(td,th){font-size:11.5px!important;padding:5px!important}
 :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>:first-child:not(.empty){padding-left:27px!important;position:sticky!important;min-width:118px!important;max-width:130px!important;text-align:left!important}
 :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>:first-child:not(.empty):before{position:absolute!important;left:5px;top:50%;transform:translateY(-50%);min-width:16px!important;text-align:center;font-weight:700!important;font-size:10px!important;margin:0!important}
 :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>th:first-child:before{content:"No."!important}
 :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>th:first-child{background:#edf4fb!important}
 #purchaseReceivingPanel#purchaseReceivingPanel .sf-table tr>td:first-child strong{font-size:11.5px!important}
 #purchaseReceivingPanel#purchaseReceivingPanel .sf-table tr>.amount{text-align:right!important;font-variant-numeric:tabular-nums}
 :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>th{font-size:10.5px!important}
 :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>td .helper{font-size:9px!important}
 :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table input,:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table select{font-size:12px!important;height:36px!important;min-height:36px!important}
 #purchaseReceivingPanel#purchaseReceivingPanel .sf-table input[type=number]{width:68px!important;text-align:right!important}
 #purchaseReceivingPanel#purchaseReceivingPanel .sf-table input[type=date]{width:133px!important}
 #purchaseReceivingPanel#purchaseReceivingPanel .sf-table .sf-remove-col{width:34px!important;text-align:center!important}
 #purchaseReceivingPanel#purchaseReceivingPanel .sf-table .sf-remove-col button{width:28px!important;height:30px!important;padding:0!important;border:1px solid #f1cacc;border-radius:6px!important;color:#a42d38!important;background:#fff6f6!important;font-size:19px!important;line-height:1!important}
}
/* Desktop stock tables: larger readable typography, stable numeric alignment and compact rows. */
@media(min-width:800px){
 body.bb-stock-desktop-parity .page .bb-work-card .section-title,body.bb-stock-desktop-parity .page .bb-products-card .section-title{font-size:16px!important}
 body.bb-stock-desktop-parity .page .field label{font-size:12px!important}
 body.bb-stock-desktop-parity .page .helper{font-size:11px!important}
 body.bb-stock-desktop-parity .bb-category-toggle .bb-current{font-size:13px!important}
 body.bb-stock-desktop-parity #bbPurchaseAddPicker select{border:1px solid #c6d7e4;border-radius:6px;padding:8px;font-size:14px}
 body.bb-stock-desktop-parity #bbPurchaseAddPicker button{background:#245fae;color:#fff;border:1px solid #245fae;border-radius:7px;padding:10px 14px;font-size:13px}
 body.bb-stock-desktop-parity :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>:is(td,th){font-size:13px!important;padding:7px 12px!important;height:auto!important;vertical-align:middle!important}
 body.bb-stock-desktop-parity :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>th{font-size:12px!important;text-align:center!important}
 body.bb-stock-desktop-parity :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>:first-child:not(.empty){padding-left:46px!important;position:sticky!important;text-align:left!important;min-width:205px!important}
 body.bb-stock-desktop-parity :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>:first-child:not(.empty):before{position:absolute!important;left:9px;top:50%;transform:translateY(-50%);min-width:26px!important;text-align:center;font-size:12px!important;font-weight:700!important;margin:0!important}
 body.bb-stock-desktop-parity :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>th:first-child:before{content:"No."!important}
 body.bb-stock-desktop-parity :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>td.amount{text-align:right!important;font-variant-numeric:tabular-nums}
 body.bb-stock-desktop-parity :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>td:first-child strong{font-size:14px!important}
 body.bb-stock-desktop-parity :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table input[type=number]{width:96px!important;text-align:right}
 body.bb-stock-desktop-parity #purchaseReceivingPanel#purchaseReceivingPanel .sf-table input[type=date]{width:150px!important}
 body.bb-stock-desktop-parity #purchaseReceivingPanel#purchaseReceivingPanel .sf-table .sf-remove-col{width:58px!important;text-align:center!important}
 body.bb-stock-desktop-parity #purchaseReceivingPanel#purchaseReceivingPanel .sf-table .sf-remove-col button{width:30px!important;height:30px!important;padding:0!important;border:1px solid #f1cacc;border-radius:6px!important;color:#a42d38!important;background:#fff6f6!important;font-size:19px!important;line-height:1!important}
 body.bb-stock-desktop-parity #purchaseReceivingPanel#purchaseReceivingPanel .sf-table td:has(input[type=date]) .helper{font-size:10px!important;margin-top:3px!important}
 body.bb-stock-desktop-parity #purchaseReceivingPanel#purchaseReceivingPanel .sf-table tr:hover>td{background:#f8fbff!important}
 body.bb-stock-desktop-parity :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>th.amount{text-align:right!important}
 body.bb-stock-desktop-parity :is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>th:first-child{background:#edf4fb!important}
 body.bb-stock-desktop-parity #purchaseReceivingPanel#purchaseReceivingPanel .sf-table td:has(input[type=date]){text-align:center!important}
}
/* Quantities have the same centered alignment in desktop and mobile grids. */
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table tr>.sf-qty{text-align:center!important;font-variant-numeric:tabular-nums}
:is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel):is(#purchaseReceivingPanel,#manualProductPanel) .sf-table input[type=number]{text-align:center!important;margin-inline:auto!important}
@media print{body.sf-print>*:not(#sfReceipt){display:none!important}#sfReceipt button{display:none!important}}
#sfReceipt{position:fixed;inset:4%;overflow:auto;background:#fff;padding:24px;color:#153759;z-index:2147483646;border:1px solid #c9d9e6;box-shadow:0 0 0 100vmax #10284488}
#sfReceipt table{min-width:0;width:100%}#sfReceipt td,#sfReceipt th{padding:8px;border-bottom:1px solid #d6e0ef}
@media print{#sfReceipt{position:static;overflow:visible;box-shadow:none;border:none}}
`);document.head.append(style);
const format=d=>d==='unknown'?'Expiry unknown':d?formatDate(d):'';
const isBatch=()=>movementType==='STOCK_DAMAGE'&&damageSource==='BATCH';
window.flowReported=false;
window.flowAvailable=(p,z)=>[p>0?'Purchased '+p:'',z>0?'Zero-Cost '+z:''].filter(Boolean).join(' · ');
window.flowBatchPool=()=> (selectedBatch()?.items||[]).map(x=>({...products.find(p=>p.productCode===x.productCode),...x,flowLimit:Number(x.purchasedPendingQty??x.purchasedRemainingQty??0)})).filter(x=>x.flowLimit>0);
let allowed=null,client='';
const supplier=()=>el('damageRecoveryClientSelect')?.value||'';
const needsSupplier=()=>['EXCHANGE_FOR_GOOD_PRODUCTS','CLIENT_BUY_BACK'].includes(el('damageClearanceTypeSelect')?.value);
window.flowLoadSupplier=async()=>{
 allowed=null;client='';
 if(!needsSupplier())return;
 const id=supplier();if(!id)throw Error('Select a supplier first.');
 const data=await rpc('bb_stock_client_products',{p_client_id:id});
 if(id!==supplier())throw Error('Supplier changed. Reopen the product list.');
 client=id;allowed=new Set((data.rows||[]).map(p=>p.productCode));
};
window.flowSupplierAllows=code=>!needsSupplier()||(supplier()===client&&allowed?.has(code));
let actor;
const unified=()=>Number(actor?.inventoryCostVersion)===2;
const loanType=t=>['CUSTOMER_BORROW','CUSTOMER_BORROW_CLEAR'].includes(t);
const usesExpiry=t=>t!=='PURCHASE'&&(!loanType(t)||unified());
function controller(){
 const c=el('controllerSelect');if(!c)return;
 c.disabled=true;
 if(!actor)return;
 if(controllers.length!==1||controllers[0]?.staffId!==actor.staffId||c.options.length!==1||c.value!=='0'){
 controllers=[actor];c.replaceChildren(new Option(actor.staffName+' — '+actor.staffId,'0'));c.value='0';
 }
}
controller();
rpc('bb_flow_context',{p_source:''}).then(a=>{actor=a;controller();later()}).catch(warn);
const source=()=>{
 const loc=pick(locations,'locationSelect')?.locationCode||'PP-01';
 if(unified()&&movementType==='CUSTOMER_BORROW_CLEAR')return 'B:'+(window.BBStockCustomerBorrow?.selectedClearBatch()?.batchId||'');
 if(isBatch()||movementType==='BACK_SALE')return 'B:'+(selectedBatch()?.batchId||'');
 if(movementType==='BATCH_STOCK'&&window.BBBatchStockSource?.isOpenBatch())return 'B:'+window.BBBatchStockSource.sourceBatchId();
 if(movementType==='DAMAGE_CLEAR')return 'D:'+loc;
 if(['BATCH_STOCK','STAFF_ALLOWANCE','STOCK_DAMAGE'].includes(movementType))return 'W:'+loc;
 return '';
};
const contexts=new Map(), state=new WeakMap();
function dates(src){
 if(!src)return Promise.resolve({});
 if(!contexts.has(src))contexts.set(src,rpc('bb_flow_context',{p_source:src}).then(x=>x.dates).catch(e=>{contexts.delete(src);throw e}));
 return contexts.get(src);
}
function editor(item,src,allow,container){
 const code=item.replacementProductCode||item.productCode||item.dataset?.code;
 let s=state.get(item);
 if(!s||s.src!==src||s.code!==code){
 s={src,code,parts:[{expiryDate:item.expiryDate||'',qty:''}]};state.set(item,s);
 }
 const root=node('div',null,'sf-dates');container.append(root);
 function draw(){
 root.replaceChildren();
 s.parts.forEach((part,i)=>{
 const row=node('div');root.append(row);
 if(s.parts.length>1){
 const q=node('input');q.type='number';q.step='any';q.min='0';q.placeholder='Qty';q.value=part.qty;q.setAttribute('aria-label','Quantity for expiry '+(i+1));q.oninput=()=>part.qty=q.value;row.append(q);
 }
 if(src){
 const select=node('select');select.setAttribute('aria-label','Expiry date for '+code);
 select.add(new Option('Select expiry',''));
 for(const d of s.options||[])if(d!=='unknown'||!allow)select.add(new Option(format(d),d));
 if(allow)select.add(new Option('Select another date','manual'));
 select.value=part.manual?'manual':part.expiryDate;
 select.onchange=()=>{part.manual=select.value==='manual';part.expiryDate=part.manual?'':select.value;draw()};
 row.append(select);
 }
 if(!src||part.manual){
 const date=node('input');date.type='date';date.value=part.expiryDate;date.setAttribute('aria-label','Expiry date for '+code);
 const label=node('small',format(part.expiryDate));date.onchange=()=>{part.expiryDate=date.value;label.textContent=format(date.value)};row.append(date,label);
 }
 if(s.parts.length>1)row.append(button('×',()=>{s.parts.splice(i,1);draw()}));
 if(i===s.parts.length-1)row.append(button('+ Date',()=>{s.parts.push({expiryDate:'',qty:''});draw()}));
 });
 }
 draw();
 if(src)dates(src).then(map=>{s.options=map[code]||[];if(!root.isConnected)return;
 if(!allow&&s.options.length===1&&!s.parts[0].expiryDate)s.parts[0].expiryDate=s.options[0];
 if(!s.parts.some(p=>p.manual))draw()
 }).catch(warn);
}
const lots=BBLots.create(rpc);
function expiryControl(item,src,allow,container,carry=false){
 const code=item.replacementProductCode||item.productCode||item.dataset?.code;
 const canonical=unified()&&!carry&&(
  movementType==='CUSTOMER_BORROW_CLEAR'||movementType==='STAFF_ALLOWANCE'||
  (movementType==='STOCK_DAMAGE'&&!isBatch())||
  ['BATCH_STOCK','BACK_SALE'].includes(movementType));
 const auto=carry||canonical||['BATCH_STOCK','BACK_SALE'].includes(movementType);
 const cfg=auto?(carry?'FEFO':movementType==='BACK_SALE'?'LEFO':'FEFO'):'';
 const qty=()=>carry?[...container.querySelectorAll('.bb-carry-qty')].reduce((n,f)=>n+Number(f.value),0):+item.qty;
 const launch=button('Select',()=>{if(!dialog.open)dialog.showModal()});
 launch.classList.add('sf-expiry-open');launch.setAttribute('aria-label','Expiry for '+(item.productName||code));
 const dialog=node('dialog',null,'sf-lot-dialog');
 const heading=node('strong',item.productName||container.querySelector('.bb-carry-desc strong')?.textContent||code);
 const close=button('Done',()=>dialog.close());
 const content=node('div'),hint=node('p');
 dialog.append(heading,hint,content,close);
 container.append(launch,dialog);
 function show(parts,err){
  const n=parts.length,unknown=parts.some(p=>p.expiryDate==='unknown');
  const label=err?'Review':!n||!parts[0].expiryDate?'Select':n>1?n+' dates':unknown?'Unknown':format(parts[0].expiryDate);
  if(launch.textContent!==label)launch.textContent=label;
  launch.dataset.tone=err?'bad':unknown?'warn':'ok';
  const text=(cfg?cfg+' · ':'')+(qty()||0)+' '+(item.unit||'units')+(err?' · '+err:'');
  if(hint.textContent!==text)hint.textContent=text
 }
 if(auto){
  const prev=state.get(item),seed=prev?.src===src&&prev?.manual?prev.parts:(!prev&&item.expirySource===src?item.expiryParts:null);
  const s={src,code,parts:[],manual:!!seed};state.set(item,s);
  // Loans, damage and allowances are not sales; preserve the existing
  // ability to move expired stock. The server still validates source lots.
  const includeExpired=canonical&&['CUSTOMER_BORROW_CLEAR','STAFF_ALLOWANCE','STOCK_DAMAGE'].includes(movementType);
  const ed=lots.mount(content,{src,code,qty,mode:cfg,seed,compact:true,requireV2:canonical,
    allowExpired:includeExpired,day:()=>[BBLots.today(),el('activityDate')?.value||''].sort().pop(),
    onChange:(ps,error)=>{s.parts=ps;show(ps,error)}});
  ed.shell.open=true;s.ed=ed;
  content.addEventListener('input',()=>s.manual=true);
  content.addEventListener('click',e=>{if(e.target.closest('button'))s.manual=!e.target.textContent.startsWith('Reset')});
  const parent=carry?container:container.closest('tr');
  parent._lotUpdate=ed.update;
  if(!parent.dataset.lotListen){parent.dataset.lotListen='1';parent.addEventListener('input',e=>{if(!e.target.closest('dialog'))queueMicrotask(()=>parent._lotUpdate?.())})}
 }else{
  editor(item,src,allow,content);
  const refresh=()=>show(state.get(item)?.parts||[],null);
  refresh();content.addEventListener('change',()=>queueMicrotask(refresh),true);content.addEventListener('click',()=>queueMicrotask(refresh),true);
  if(src)dates(src).then(refresh).catch(()=>{})
 }
}

function parts(item,qty,src){
 const s=state.get(item);
 if(!s||s.src!==src)throw Error('Review product expiry dates.');
 if(s.ed)return s.ed.read(qty);
 const out=s.parts.map(p=>({expiryDate:p.expiryDate,qty:s.parts.length===1?Number(qty):Number(p.qty)}));
 if(out.some(p=>!p.expiryDate||!(p.qty>0))||Math.abs(out.reduce((a,p)=>a+p.qty,0)-Number(qty))>0.000001)throw Error(s.code+' · Choose an expiry for each quantity. Split quantities must equal '+qty+'.');
 return out;
}
window.flowCarry=(host,id)=>{
 for(const row of host.querySelectorAll('.bb-carry-item')){
 const field=row.querySelector('.bb-carry-purchased');
 if(+row.querySelector('.bb-carry-zero').max===0){row.querySelector('.bb-carry-zero').closest('label').hidden=true;row.querySelector('.bb-carry-source-split').hidden=true}
 expiryControl(field,'B:'+id,false,row,true);
 }
};
window.flowCarryPrepare=(lines,id)=>{
 for(const line of lines){const field=[...document.querySelectorAll('#bbCarryLines .bb-carry-purchased')].find(f=>f.dataset.code===line.productCode);line.expiryParts=parts(field,line.qty,'B:'+id)}
};
const report=button('Reported Damage',async()=>{
 if(!window.flowReported)await pending();
 if(items.length&&!confirm('Clear the current draft and switch damage entry method?'))return;
 items=[];renderItems();updatePreview();window.flowReported=!window.flowReported;window.flowResetReports();el('batchSelect').value='';
 await window.flowRefreshReports();sync();
});
const loadReport=button('Load Damage Report',async()=>{
 const id=selectedBatch()?.batchId;if(!id)return;
 if(items.length&&!confirm('Replace the current draft with this report?'))return;
 try{
 const result=await rpc('bb_batch_damage_pending',{p_batch_id:id});
 if(!isBatch()||selectedBatch()?.batchId!==id)return;
 if(!(result.items||[]).length)throw Error('No pending damage for this batch.');
 window.flowReported=true;await window.flowRefreshReports();
 if(selectedBatch()?.batchId!==id||!window.BBReportedDamageReceiving.ready())throw Error('Reopen the pending batch.');
 items=result.items.filter(x=>+x.currentDamageQty>0).map(x=>({...products.find(p=>p.productCode===x.productCode),productName:x.productName||x.productCode,productCode:x.productCode,qty:+x.currentDamageQty,unitCost:0,availableBefore:+x.currentDamageQty}));
 renderItems();updatePreview();sync();
 }catch(e){warn(e)}
});
el('batchSelect').after(report,loadReport);
let pendingIds=new Set();
async function pending(){if(!isBatch())return;try{const data=await rpc('bb_warehouse_pending_batch_damage');pendingIds=new Set(data.batches.map(x=>x.batchId));sync()}catch(e){warn(e)}}
function table(id){
 const body=el(id),tbl=body?.closest('table');if(!tbl)return;
 const purchase=id==='purchaseReceiveRows';
 if(!purchase&&loanType(movementType)&&!unified()){tbl.classList.remove('sf-table','sf-phone','sf-has-z');tbl.querySelectorAll('.sf-exp').forEach(c=>c.remove());return}
 tbl.classList.add('sf-table');tbl.parentElement.classList.add('sf-scroll');
 const head=tbl.tHead?.rows[0];if(!head)return;
 const rows=[...body.rows].filter(r=>r.cells.length>1);
 const batch=movementType==='BATCH_STOCK'&&!purchase;
 const zero=batch&&items.some(x=>+x.zeroCostAvailableBefore>0||+x.zeroCostQty>0);
 for(const [i,th] of [...head.cells].entries()){
 if(th.classList.contains('sf-exp'))continue;
 const title=th.textContent.trim();
 const qty=th.classList.contains('amount')&&!/cost|price/i.test(title)||/^(?:P\.O|Received|Remaining|Receiving|Qty|Purchased Available|Zero-Cost Available|Purchased Out|Zero-Cost Out|Batch Qty)$/i.test(title);
 th.classList.toggle('sf-qty',qty);
 for(const tr of rows)tr.cells[i]?.classList.toggle('sf-qty',qty);
 const hide=['Movement','Code','Available Before'].includes(title)||(!purchase&&title==='Unit Cost')||(batch&&!zero&&/Zero-Cost|Batch Qty/.test(title));
 th.classList.toggle('sf-hide',hide);
 for(const tr of rows)tr.cells[i]?.classList.toggle('sf-hide',hide);
 }
 if(purchase){
 {
   if(!head.querySelector('.sf-remove-col'))head.append(node('th','', 'sf-remove-col'));
   for(const tr of rows){
     if(tr.querySelector('.sf-remove-col'))continue;
     const b=tr.querySelector('button.remove');if(!b)continue;
     const br=b.previousElementSibling;if(br?.tagName==='BR')br.remove();
     const cell=node('td',null,'sf-remove-col');tr.append(cell);cell.append(b);
     b.textContent='×';b.setAttribute('aria-label','Remove product');b.title='Remove product';
   }
 }
 return;
 }
 if(!head.querySelector('.sf-exp'))head.append(node('th','Expiry','sf-exp'));
 tbl.classList.add('sf-phone');tbl.classList.toggle('sf-has-z',zero);
 for(const [index,h] of [...head.cells].entries()){
  const title=h.textContent.trim(),slot=index===0?'name':title==='Purchased Out'||title==='Qty'?'qty':title==='Zero-Cost Out'&&zero?'zero':title===''?'remove':'';
  if(slot==='qty')h.dataset.short=batch&&zero?'P':'QTY';else if(slot==='zero')h.dataset.short='Z';else delete h.dataset.short;
  for(const c of [h,...rows.map(r=>r.cells[index])])if(c){if(slot)c.dataset.slot=slot;else delete c.dataset.slot}
 }
 rows.forEach((tr,i)=>{
 const item=items[i];if(!item)return;
 const remove=tr.querySelector('button.remove');
 if(remove&&document.body.classList.contains('bb-stock-mobile')&&remove.textContent!=='×'){remove.setAttribute('aria-label','Remove '+(item.productName||'product'));remove.textContent='×'}
 tr.cells[0].classList.toggle('mixed',+item.zeroCostQty>0);
 if(batch)for(const z of tr.querySelectorAll('.bb-zero input'))z.style.visibility=+item.zeroCostAvailableBefore>0||+item.zeroCostQty>0?'visible':'hidden';
 const src=source(),old=tr.querySelector('.sf-exp');
 if(old&&old._item===item&&old._src===src&&old._v2===unified())return;
 old?.remove();const cell=node('td',null,'sf-exp');cell._item=item;cell._src=src;cell._v2=unified();tr.append(cell);
 expiryControl(item,src,!src||isBatch(),cell);
 });
}
function polish(){
 const icons=window.BBMobileFunctionIconsV1;
 for(const [id,glyph] of [['flowInBtn','arrow-down-to-line'],['flowOutBtn','arrow-up-from-line'],['refreshBtn','rotate-ccw']]){
  const b=el(id);if(b&&!b.querySelector('svg')){
   for(const n of [...b.childNodes])if(n.nodeType===3)n.data=n.data.replace(/^\s*(?:[\p{Extended_Pictographic}\uFE0F]|↪|↩|↻)+\s*/u,'');
   const span=node('span',null,'sf-icon');span.innerHTML=icons.named(glyph);b.prepend(span);
  }
 }
 const glyphs={PURCHASE:'shopping-cart',RECEIVE_FROM_CLIENT:'package',CUSTOMER_BORROW:'users',BACK_SALE:'rotate-ccw',DAMAGE_EXCHANGE_RECEIVE:'packages',BATCH_STOCK:'truck',CUSTOMER_BORROW_CLEAR:'clipboard-check',STOCK_DAMAGE:'alert-triangle',STAFF_ALLOWANCE:'users',DAMAGE_CLEAR:'archive'};
 for(const b of document.querySelectorAll('.bb-mobile-category-btn')){
 const span=b.querySelector('span');if(span&&!span.querySelector('svg'))span.innerHTML=icons.named(glyphs[b.dataset.type]||'package');
 }
 for(const e of document.querySelectorAll('.page h1,.page button,.page strong,.page label,.page .section-title,.page option,#bbCategoryCurrent,.page summary,.page .helper')){
 for(const n of [...e.childNodes])if(n.nodeType===3){
 const old=n.data;let v=old.replace(/Client Buy Back/gi,'Return to Supplier').replace(/Stock In-Out Keyin/i,'Stock-Flow');
 const glyph=/^\s*(?:[\p{Extended_Pictographic}\uFE0F]|↪|↩|↻)+\s*/u;
 if(glyph.test(v)){
 v=v.replace(glyph,'');
 if(e.tagName!=='OPTION'&&!e.querySelector('svg')&&!e.closest('.bb-mobile-category-btn')){const icon=node('span',null,'sf-icon');icon.innerHTML=icons.named(e.tagName==='H1'?'arrow-left-right':/note/i.test(v)?'file-text':/product/i.test(v)?'package':glyphs[movementType]||'layers');e.insertBefore(icon,n)}
 }
 if(v!==old)n.data=v;
 }
 }
}
function sync(){
 polish();
 const launcher=el('bbMobileProductLauncher'),card=el('manualProductPanel')?.closest('.bb-products-card');
 if(launcher&&card&&launcher.parentElement!==card)card.querySelector('.section-title')?.after(launcher);
 for(const [id,glyph] of [['damageWarehouseBtn','warehouse'],['damageBatchBtn','truck']]){
 const icon=el(id)?.querySelector('.sf-icon');if(icon&&!icon.dataset.damage){icon.dataset.damage='1';icon.innerHTML=window.BBMobileFunctionIconsV1.named(glyph)}
 }
 controller();document.body.classList.toggle('sf-batch',isBatch());
 const picker=el('batchSelect');
 for(const o of picker.options){
   if(!o.value)continue;
   const hide=isBatch()&&!window.flowReported&&pendingIds.has(openBatches[Number(o.value)]?.batchId);
   if(hide){o.dataset.sfPending='1';o.hidden=true}
   else if(o.dataset.sfPending){o.hidden=false;delete o.dataset.sfPending}
 }
 report.hidden=!isBatch();loadReport.hidden=!isBatch()||!pendingIds.has(selectedBatch()?.batchId);
 const label=window.flowReported?'Manual Key-in':'Reported Damage';if(report.textContent!==label)report.textContent=label;
 for(const [id,title] of [['allocationPrefill','Load Saved Stock Allocation'],['batchTransferPrefill','Load Saved Batch Transfer']]){
 const box=el(id);if(!box||box.dataset.flowToggle)continue;
 const d=node('details');d.append(node('summary',title,'sf-summary'));while(box.firstChild)d.append(box.firstChild);box.append(d);box.dataset.flowToggle='1';
 }
 table('purchaseReceiveRows');table('itemRows');
}
function receipt(r,d){
 if(!r.flowDocument)return;
 el('sfReceipt')?.remove();
 const box=node('article');box.id='sfReceipt';
 box.append(node('h2','BIG BROTHER'),node('h3',d.clearanceType==='CLIENT_BUY_BACK'?'Return to Supplier':'Damage Exchange Receipt'),node('p',r.flowDocument+' · '+format(d.activityDate)+' · '+(r.clientName||d.clientId)));
 const t=node('table'),h=t.createTHead().insertRow();for(const title of ['No.','Product','Expiry Date','Qty'])h.append(node('th',title));
 const b=t.createTBody();let i=0;
 for(const line of r.flowLines||d.items)for(const part of line.expiryParts){const row=b.insertRow();for(const value of [++i,line.productName||line.productCode,format(part.expiryDate),part.qty+' '+(line.unit||'')])row.insertCell().textContent=value}
 box.append(t,node('p',d.note),node('p','Prepared by '+actor.staffName+' · Supplier received by __________________'),button('Print / Save PDF',()=>window.print()),button('Close',()=>{box.remove();document.body.classList.remove('sf-print')}));
 document.body.classList.add('sf-print');document.body.append(box);
}
const base=window.buildPayload;
const baseValidate=window.validate;
const prepared=new WeakMap();
const {expiryPayload:finalize,payloadIdentity}=window.BBStockFlowContract;
const expiryPayload=d=>finalize(d,{version:actor?.inventoryCostVersion,rows:items,readParts:(item,q)=>parts(item,q,source())});
window.buildPayload=function(){
 const d=base.apply(this,arguments);
 if(isBatch())d.damageEntry=window.flowReported?'reported':'manual';
 if(usesExpiry(d.movementType)){
  for(const [i,x] of d.items.entries()){
   const it=items[i];if(it&&state.has(it))x.expiryParts=state.get(it).parts.map(p=>({...p}));
  }
 }
 return d;
};
window.validate=function(d){
 const err=baseValidate.apply(this,arguments);if(err)return err;
 if(!actor)return 'Signed-in staff identity unavailable. Refresh the form.';
 if(!unified())return '';
 try{
  // Finalize before the legacy save handler assigns its request ID.
  expiryPayload(d);prepared.set(d,payloadIdentity(d));return '';
 }catch(e){return e.message||String(e)}
};
const oldFingerprint=window.buildSaveFingerprint;
window.buildSaveFingerprint=d=>unified()?payloadIdentity(d):JSON.stringify([oldFingerprint(d),d.damageEntry,d.items.map(x=>x.expiryParts)]);
const post=window.apiPost;
window.apiPost=async function(action,d){
 if(action!=='saveStockMovement')return post.apply(this,arguments);
 if(!actor)throw Error('Signed-in staff identity unavailable. Refresh the form.');
 if(unified()){
  if(!d.requestId||prepared.get(d)!==payloadIdentity(d))throw Error('Stock details changed. Review and save again.');
 }else{
  // Preserve the existing V1 request/expiry behavior during staged rollout.
  expiryPayload(d);
 }
 const r=await rpc('bb_flow_save',{p_payload:d});contexts.clear();lots.clear();
 if(r.success&&r.flowDocument)receipt(r,d);
 return r;
};
let scheduled=false,observer;
function reconcile(){
  sync();
  observer?.takeRecords();
}
function later(){
  if(scheduled)return;
  scheduled=true;
  queueMicrotask(()=>{scheduled=false;reconcile()});
}
function startPresentation(){
  try{
    // All earlier UI extensions have registered their startup listeners.
    document.dispatchEvent(new Event('bb-stock-flow-bootstrap'));
    observer=new MutationObserver(reconcile);
    observer.observe(document.body,{childList:true,characterData:true,subtree:true});
    reconcile();
    if(!el('bbMobileCategoryCard')||!el('bbMobileProductLauncher')||!el('purchaseReceiveRows')?.closest('table')?.classList.contains('sf-table')){
      throw Error('Stock-Flow workspace initialization incomplete.');
    }
    window.BBStockFlowBootReady?.();
  }catch(error){
    console.error('Stock-Flow initialization failed',error);
    window.BBStockFlowBootFail?.();
  }
}
document.addEventListener('change',e=>{
 if(e.target.id==='activityDate')for(const row of document.querySelectorAll('#itemRows tr,.bb-carry-item'))row._lotUpdate?.();
 if(['damageRecoveryClientSelect','damageClearanceTypeSelect'].includes(e.target.id)&&movementType==='DAMAGE_CLEAR'){items=[];renderItems();updatePreview()}
 if(e.target.id==='movementCategorySelect')window.flowReported=false;
 later();
});
document.addEventListener('click',e=>{
 if(e.target.closest('#refreshBtn')){contexts.clear();lots.clear();for(const cell of document.querySelectorAll('#itemRows .sf-exp'))cell._src=null}
 if(e.target.closest('#damageWarehouseBtn,#flowInBtn,#flowOutBtn,.bb-mobile-category-btn'))window.flowReported=false;
 if(e.target.closest('#damageBatchBtn,[data-type="STOCK_DAMAGE"],#refreshBtn'))setTimeout(pending,160);
 later();
});
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',startPresentation,{once:true});else startPresentation();
})();
