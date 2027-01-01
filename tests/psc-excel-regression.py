from openpyxl import load_workbook
import os, pathlib
p=pathlib.Path(os.environ['PSC_TEST_OUTPUT'])
w=load_workbook(p/'closed.xlsx')
assert w.sheetnames==['Stock Summary','Transactions']
summary=list(w['Stock Summary'].values)
assert any(r[1]=='Ausfresh 2L' and r[3:8]==(118,5,298,362,59) for r in summary)
tx=list(w['Transactions'].values)
assert len(tx)==6, tx
assert all(r[10]=='Valid' for r in tx[1:])
assert w['Transactions']['B2'].data_type=='s' and w['Transactions']['B2'].value.startswith('=')
v=load_workbook(p/'verification.xlsx')
assert any(r[1]=='Ausfresh 2L' and r[3:6]==(59,57,-2) for r in v.active.values)
assert any(r[0]=='Staff explanation' and r[1]=='=Missing stock' for r in v.active.values)
assert all(c.data_type!='f' for ws in v for row in ws for c in row)
print('PASS both real XLSX workbooks open, numeric quantities preserved, text never treated as formulas')
