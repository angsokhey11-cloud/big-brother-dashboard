#!/usr/bin/env bash
set -euo pipefail
root="$(pwd)/inventory-v2-prep"
bundle="$root/frontend/remaining-stock-patches"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mgmt="$work/big-brother-stock-managemenet"
report="$work/big-brother-stock-report"
mkdir -p "$mgmt" "$report"
cp "$root"/tests/quantity-picker-source/* "$mgmt/"
prior="$root/frontend/quantity-picker-patches"
(cd "$mgmt";git apply "$prior/big-brother-stock-managemenet.patch")
cp "$prior/stock-quantity-picker.js" "$mgmt/"
prior="$root/frontend/stock-flow-patches"
cp "$prior/stock-flow-contract.js" "$mgmt/"
cp "$root"/tests/stock-flow-source/expiry-lots.js "$mgmt/"
(cd "$mgmt";git apply --include=expiry-lots.js "$prior/big-brother-stock-managemenet.patch")
cp "$root"/tests/remaining-stock-source/big-brother-stock-managemenet/* "$mgmt/"
cp "$root"/tests/remaining-stock-source/big-brother-stock-report/* "$report/"
verify(){
 node - "$bundle/manifest.json" "$work" "$1" <<'JS'
const fs=require('fs'),path=require('path'),cp=require('child_process'),assert=require('assert/strict');
const [manifest,dir,phase]=process.argv.slice(2);
for(const e of JSON.parse(fs.readFileSync(manifest))){
 const expected=e[phase+'Blob'],file=path.join(dir,e.repo,e.path);
 assert.equal(cp.execFileSync('git',['hash-object',file],{encoding:'utf8'}).trim(),expected,e.path);
}
JS
}
verify before
for repo in big-brother-stock-managemenet big-brother-stock-report; do
 (cd "$work/$repo";git apply --check "$bundle/$repo.patch";git apply "$bundle/$repo.patch")
done
verify after
for file in "$mgmt"/*.js "$report"/*.js; do node --check "$file"; done
node - "$work" <<'JS'
const fs=require('fs'),path=require('path'),vm=require('vm'),dir=process.argv[2];
for(const repo of fs.readdirSync(dir)){
 for(const f of fs.readdirSync(path.join(dir,repo)).filter(f=>f.endsWith('.html'))){
  const html=fs.readFileSync(path.join(dir,repo,f),'utf8');
  for(const match of html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi))if(!/type=["']module/.test(match[0]))new vm.Script(match[1],{filename:f});
  if(repo==='big-brother-stock-managemenet'&&['index.html','mobile.html'].includes(f)){
   const qty=html.indexOf('stock-quantity-picker.js?v=20261227-stockreadv2'),flow=html.indexOf('stock-flow.js?v=20261227-stockreadv2');
   if(qty<0||flow<=qty)throw Error('Wrong versioned loader order: '+f);
  }
 }
}
JS
# New picker suite extends previous coverage to damaged warehouse balance.
sed "s/movement='DAMAGE_CLEAR';assert.equal(await picker.prepare(),false);/movement='DAMAGE_CLEAR';scope='D:P';assert.equal(await picker.prepare(),true);assert.equal(picker.available('A'),9);assert.throws(()=>picker.read('A',0.00001),\/four decimal\/);assert.equal(picker.read('A',1.0001).qty,1.0001);/" "$root/tests/quantity-picker-test.mjs" > "$work/picker.mjs"
node "$work/picker.mjs" "$mgmt"
node "$root/tests/quantity-picker-wiring-test.mjs" "$mgmt"
node "$root/tests/stock-flow-wiring-test.mjs" "$mgmt"
node "$root/tests/remaining-stock-ui-test.mjs" "$work"
# Apply the subsequent batch editor candidate to the already verified V2 report.
editor="$root/frontend/batch-editor-patches"
node - "$editor/manifest.json" "$report" before <<'JS'
const fs=require('fs'),cp=require('child_process'),path=require('path'),assert=require('assert/strict'),[f,dir,phase]=process.argv.slice(2),e=JSON.parse(fs.readFileSync(f));assert.equal(cp.execFileSync('git',['hash-object',path.join(dir,e.path)],{encoding:'utf8'}).trim(),e[phase+'Blob']);
JS
(cd "$report";git apply --check "$editor/big-brother-stock-report.patch";git apply "$editor/big-brother-stock-report.patch")
node - "$editor/manifest.json" "$report" after <<'JS'
const fs=require('fs'),cp=require('child_process'),path=require('path'),assert=require('assert/strict'),[f,dir,phase]=process.argv.slice(2),e=JSON.parse(fs.readFileSync(f));assert.equal(cp.execFileSync('git',['hash-object',path.join(dir,e.path)],{encoding:'utf8'}).trim(),e[phase+'Blob']);
JS
node --check "$report/batch-v2-page.js"
node "$root/tests/batch-edit-ui-test.mjs" "$report"
