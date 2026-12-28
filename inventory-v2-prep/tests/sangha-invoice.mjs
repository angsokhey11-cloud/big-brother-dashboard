// Node 24. Supply the separately retrieved bb-staff-assistant-v3 index.ts.
// Only extracts invoice presentation functions. No webhook or network.
import vm from 'node:vm';
import fs from 'node:fs';
import assert from 'node:assert/strict';
import {stripTypeScriptTypes} from 'node:module';
const source=fs.readFileSync(process.argv[2],'utf8');
const helpers=source.split('\n').filter(l=>/^const (num|val|money|fmtDate|esc)=/.test(l));
assert.equal(helpers.length,5);
const functions=['customerInvoices','outstanding','invoiceOpen'].map(name=>{
 const start=source.indexOf('async function '+name+'(');
 assert.ok(start>=0);
 const end=source.indexOf('\n}',start);
 return name==='customerInvoices'?source.slice(start,source.indexOf('\n',start)):source.slice(start,end+2);
});
// Reproduced synthetic result from staging-legacy-return.sql after the final reversal.
const [invoice]=[{"invoice_id":"IV2-DIRECT","invoice_no":"IV2-101","invoice_date":"2026-11-30","customer_id":"IV2-CUST","customer_name_snapshot":"Synthetic customer","location_code":"PP-01","currency":"USD","grand_total":"25.00","amount_paid":"0.00","outstanding":"0.00","status":"Reversed","lines":[{"qty":5,"line_total":25,"unit_price":5,"product_name_snapshot":"Synthetic product"}]}];
const items=[invoice,{...invoice,invoice_no:'OPEN-KHR',currency:'KHR',outstanding:31000,status:'Unpaid'}];
let rendered='';
const ctx=vm.createContext({
 db:()=>({from(table){
  assert.ok(['invoices','invoice_lines'].includes(table));
  return {select(fields){assert.doesNotMatch(fields,/cost|stock/i);return this},eq(k,v){assert.equal(v,invoice[k]);return this},
   maybeSingle(){return {data:invoice}},order(){return table==='invoices'?this:{data:invoice.lines}},limit(){return {data:items}}}
 }}),
 locationMap:async()=>({'PP-01':'Synthetic warehouse'}),save:async()=>({}),show:async(chat,state,text)=>{rendered=text},
 nav:()=>[],phrase:(a,kh,en)=>en,kb:x=>x,filterKeys:(a,x)=>x
});
vm.runInContext(stripTypeScriptTypes([...helpers,...functions].join('\n')),ctx);
await ctx.invoiceOpen('offline',{},invoice.invoice_id);
assert.match(rendered,/Synthetic product × 5 @ \$5\.00/);
assert.match(rendered,/30-Nov-2026/);
assert.match(rendered,/Outstanding: \$0\.00/);
assert.match(rendered,/Status: Reversed/);
assert.doesNotMatch(rendered,/zero.cost|purchased|cogs/i);
await ctx.outstanding('offline',{}, {customer_id:invoice.customer_id,customer_name:'Synthetic customer',location_code:'PP-01'});
assert.match(rendered,/Open invoices: 1/);
assert.match(rendered,/៛31,000/);
assert.doesNotMatch(rendered,/IV2-101/);
console.log('PASS Sangha invoice detail and outstanding summary after historical reversal');
