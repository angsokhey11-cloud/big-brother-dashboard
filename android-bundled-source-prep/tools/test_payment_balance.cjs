const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const read=p=>fs.readFileSync(path.join(process.argv[2],path.basename(p)),'utf8');
const splitBalance=read('big-brother-invoice-generator/split-payment-v1.js'),bankBalance=read('big-brother-invoice-generator/invoice-bank-currency-equivalent-v1.js');
for(const script of [splitBalance,bankBalance])new Function(script);

const balanceNodes={};
for(const id of ['paymentMethod','grandTotal','currency','splitCashAmount','splitBankAmount','amountPaid','bbPartialPaymentBalance','splitPaymentHelp','bbApplyCashRemainder','bbApplyBankRemainder','bbPaymentBalanceNote','bbActualBankAmount','bbActualBankCurrency','exchangeRate','transactionId','bbInvoiceBankEquivalentV1','bbBankEquivalentText','bbBankEquivalentAvailable','bbBankEquivalentApply'])balanceNodes[id]={value:'',textContent:'',style:{},dispatchEvent(){},setAttribute(){},removeAttribute(){}};
const balanceDoc={getElementById:id=>balanceNodes[id]||null,readyState:'loading',addEventListener(){}};
const balanceWin={getCurrency:()=>balanceNodes.currency.value,getExchangeRate:()=>Number(balanceNodes.exchangeRate.value),bbGetSelectedCustomerForBank:()=>({customerId:'test'})};
const bankTest=new Function('window','document',bankBalance.slice(bankBalance.indexOf('const $='),bankBalance.indexOf('function apply(){'))+'return {update,setSelection:v=>selection=v};')(balanceWin,balanceDoc);
const splitTest=new Function('window','document','Event',splitBalance.slice(splitBalance.indexOf('  const METHOD='),splitBalance.indexOf('  function applyUI(){'))+'return {updateStatus,candidate,applyRemainder};')(balanceWin,balanceDoc,function(){});
Object.assign(balanceNodes.paymentMethod,{value:'Cash + Bank'});balanceNodes.grandTotal.textContent='243.12';balanceNodes.currency.value='USD';balanceNodes.splitBankAmount.value='22.04';balanceNodes.exchangeRate.value='4060';balanceNodes.bbActualBankAmount.value='89500';balanceNodes.bbActualBankCurrency.value='KHR';
assert.equal(splitTest.candidate('splitCashAmount').amount,221.08);splitTest.applyRemainder('splitCashAmount');assert.equal(balanceNodes.splitCashAmount.value,'221.08');assert.equal(balanceNodes.splitBankAmount.value,'22.04');
balanceNodes.splitBankAmount.value='';assert.equal(splitTest.candidate('splitBankAmount').amount,22.04);balanceNodes.splitCashAmount.value='220';assert.equal(splitTest.candidate('splitBankAmount'),null);
balanceNodes.currency.value='KHR';balanceNodes.grandTotal.textContent='987000';balanceNodes.splitCashAmount.value='';balanceNodes.splitBankAmount.value='89500';assert.equal(splitTest.candidate('splitCashAmount').amount,897500);
balanceNodes.paymentMethod.value='Partially Paid in Cash';balanceNodes.currency.value='USD';balanceNodes.grandTotal.textContent='243.12';balanceNodes.amountPaid.value='22.04';splitTest.updateStatus();assert(balanceNodes.bbPartialPaymentBalance.textContent.includes('221.08'));
balanceNodes.paymentMethod.value='Bank';bankTest.update();assert(balanceNodes.bbBankEquivalentAvailable.textContent.includes('221.08'));
console.log('PASS live payment balance: USD/KHR, bank cap, partial credit, full bank shortfall, click-only correction');
