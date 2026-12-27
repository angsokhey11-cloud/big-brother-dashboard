#!/usr/bin/env bash
set -euo pipefail
root="$(pwd)/inventory-v2-prep"
tmp="$(mktemp -d)";trap 'rm -rf "$tmp"' EXIT
cp -a "$root/tests/invoice-quantity-source/." "$tmp"
python - "$root" "$tmp" <<'PY'
import json, pathlib, hashlib, subprocess, sys
root,tmp=map(pathlib.Path,sys.argv[1:])
def sha(p):
 data=p.read_bytes()
 return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
for layer,repo in [('invoice-quantity-patches','big-brother-invoice-generator'),('reversal-patches','big-brother-invoice-reversal')]:
 p=root/'frontend'/layer
 rows=json.loads((p/'manifest.json').read_text())
 for x in rows:
  assert x['repository'].split('/')[-1]==repo and sha(tmp/repo/x['path'])==x['beforeBlob'],x
 subprocess.run(['git','apply','--check',str(p/(repo+'.patch'))],cwd=tmp/repo,check=True)
 subprocess.run(['git','apply',str(p/(repo+'.patch'))],cwd=tmp/repo,check=True)
 for x in rows:
  assert sha(tmp/repo/x['path'])==x['afterBlob'],x
print('PASS source and candidate blob leases')
PY
node "$root/tests/invoice-quantity-client-test.mjs" "$tmp"
python3 "$root/tests/browser-smoke.py" "$tmp"
