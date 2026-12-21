const assert=require('node:assert/strict'),path=require('node:path'),X=require(path.resolve(process.argv[2]));
assert.equal(X.version,'0.20.3');
const rows=[['Product','Qty','Price','Customer'],['Milk',12,3.74,'ភ្នំពេញ'],['Yogurt',2,2800,'សៀមរាប']];
const wb=X.utils.book_new();X.utils.book_append_sheet(wb,X.utils.aoa_to_sheet(rows),'Purchase');X.utils.book_append_sheet(wb,X.utils.aoa_to_sheet([['Invoice'],['INV-001']]),'Invoices');
const out=X.write(wb,{bookType:'xlsx',type:'buffer'});const parsed=X.read(out,{type:'buffer'});
assert.deepEqual(parsed.SheetNames,['Purchase','Invoices']);assert.deepEqual(X.utils.sheet_to_json(parsed.Sheets.Purchase,{header:1}),rows);
assert.equal(X.SSF.parse_date_code(46022).y,2025);
console.log('PASS SheetJS 0.20.3 workbook round trip, Khmer, quantities and prices');
