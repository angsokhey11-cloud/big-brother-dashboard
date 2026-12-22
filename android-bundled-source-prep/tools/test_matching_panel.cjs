const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const nodes=new Map(),listeners={};
function node(id,value=''){
 const e={id,value,hidden:false,style:{},textContent:'',handlers:{},addEventListener(t,f){this.handlers[t]=f},dispatchEvent(ev){ev.target=this;document.dispatchEvent(ev)},focus(){},select(){},insertAdjacentElement(_where,el){nodes.set(el.id,el)}};
 Object.defineProperty(e,'innerHTML',{set(markup){for(const match of markup.matchAll(/id="([^"]+)"/g))node(match[1]);}});
 e.parentElement=e;nodes.set(id,e);return e;
}
for(const [id,val] of Object.entries({currency:'USD',paymentMethod:'Bank',exchangeRate:'4060',transactionId:'t1',bbActualBankAmount:'120000',bbActualBankCurrency:'KHR',amountPaid:'0',splitCashAmount:'0',splitBankAmount:'0'}))node(id,val);
node('grandTotal').textContent='$30.00';
const document={readyState:'loading',getElementById:id=>nodes.get(id)||null,createElement:()=>node('temp'),addEventListener(t,f){(listeners[t]??=[]).push(f)},dispatchEvent(ev){for(const f of listeners[ev.type]||[])f(ev)}};
const window={calculate(){},bbGetSelectedCustomerForBank:()=>({customerId:'c1'})};
class E{constructor(type,opts={}){this.type=type;Object.assign(this,opts)}}
let copied='';
const context=vm.createContext({document,window,Event:E,CustomEvent:E,navigator:{clipboard:{writeText:async v=>{copied=v}}},setTimeout:()=>{},console});
vm.runInContext(fs.readFileSync(process.argv[2],'utf8'),context);
document.dispatchEvent(new E('DOMContentLoaded'));
const $=id=>nodes.get(id),row=$('bbBankMatchingRate'),v=$('bbBankMatchingRateValue');
function set(id,value,event='input'){$(id).value=String(value);$(id).dispatchEvent(new E(event,{bubbles:true}));}
(async()=>{
 assert.equal(v.value,'4000');assert(!row.hidden);assert.equal($('exchangeRate').value,'4060');
 await $('bbBankMatchingRateCopy').handlers.click();assert.equal(copied,'4000');
 set('bbActualBankAmount',121800);assert.equal(v.value,'4060');
 set('bbActualBankAmount',0);assert(row.hidden&&!v.value);
 set('bbActualBankAmount',120000);set('paymentMethod','Partially Paid in Bank','change');assert(row.hidden);
 set('paymentMethod','Cash + Bank','change');assert(row.hidden);
 set('paymentMethod','Bank','change');set('currency','KHR','change');set('bbActualBankCurrency','USD','change');$('grandTotal').textContent='120,000៛';set('bbActualBankAmount',30);window.calculate();assert(!row.hidden);assert.equal(v.value,'4000');
 set('bbActualBankAmount',29.97);assert.equal(v.value,'4004.004004');
 set('exchangeRate',0);assert(!row.hidden);assert.equal(v.value,'4004.004004');
 set('bbActualBankCurrency','KHR','change');assert(row.hidden);
 set('bbActualBankCurrency','USD','change');set('exchangeRate',4060);$('grandTotal').textContent='0៛';window.calculate();assert(row.hidden);
 $('grandTotal').textContent='120,000៛';window.calculate();assert.equal(v.value,'4004.004004');
 set('bbActualBankAmount',30);document.dispatchEvent(new E('bb:registered-bank-selected',{detail:{customer_id:'c1',transaction_id:'t1',remaining_amount:30,approved_exchange_rate:4065}}));
 assert($('bbBankEquivalentAvailable').textContent.includes('differs from the registered approved rate'));assert.equal(v.value,'4000');assert.equal($('exchangeRate').value,'4060');assert.equal($('bbActualBankAmount').value,'30');
 context.navigator.clipboard.writeText=async()=>{throw Error('denied')};await $('bbBankMatchingRateCopy').handlers.click();assert.equal($('bbBankMatchingRateCopy').textContent,'Rate selected');
 console.log('PASS matching rate panel: two-way calculation, changes, copy, partial/same-currency guards, and approved bank mismatch preserved');
})().catch(e=>{console.error(e);process.exitCode=1});
