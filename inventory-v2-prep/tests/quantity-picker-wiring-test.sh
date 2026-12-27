#!/usr/bin/env bash
set -euo pipefail
root="$(pwd)"
bundle="$root/inventory-v2-prep/frontend/quantity-picker-patches"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp "$root"/inventory-v2-prep/tests/quantity-picker-source/* "$work/"
verify(){
 node - "$bundle/manifest.json" "$work" "$1" <<'JS'
const fs=require('fs'),path=require('path'),cp=require('child_process'),assert=require('assert/strict');
const [manifest,dir,phase]=process.argv.slice(2);
for(const e of JSON.parse(fs.readFileSync(manifest))){
 const expected=e[phase+'Blob'],file=path.join(dir,e.path);
 if(expected===null){assert.ok(!fs.existsSync(file));continue}
 assert.equal(cp.execFileSync('git',['hash-object',file],{encoding:'utf8'}).trim(),expected,e.path);
}
JS
}
verify before
(cd "$work"; git apply --check "$bundle/big-brother-stock-managemenet.patch"; git apply "$bundle/big-brother-stock-managemenet.patch")
cp "$bundle/stock-quantity-picker.js" "$work/"
verify after
for file in "$work"/*.js; do node --check "$file"; done
node - "$work" <<'JS'
const fs=require('fs'),path=require('path'),vm=require('vm'),dir=process.argv[2];
for(const name of ['index.html','mobile.html']){
 const html=fs.readFileSync(path.join(dir,name),'utf8');
 for(const match of html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi))new vm.Script(match[1],{filename:name});
 const qty=html.indexOf('stock-quantity-picker.js?v=20261227-quantityv2'),flow=html.indexOf('stock-flow.js?v=20261227-quantityv2');
 if(qty<0||flow<=qty)throw Error('Incorrect versioned loader order: '+name);
}
JS
node inventory-v2-prep/tests/quantity-picker-test.mjs "$work"
node inventory-v2-prep/tests/quantity-picker-wiring-test.mjs "$work"
# Also rerun the previously staged stock-flow save/expiry integration against the newest shared adapter.
prior="$root/inventory-v2-prep/frontend/stock-flow-patches"
cp "$root/inventory-v2-prep/tests/stock-flow-source/expiry-lots.js" "$work/"
(cd "$work"; git apply --include=expiry-lots.js "$prior/big-brother-stock-managemenet.patch")
cp "$prior/stock-flow-contract.js" "$work/"
node inventory-v2-prep/tests/stock-flow-wiring-test.mjs "$work"
(cd "$work"; git apply --include=mobile.html --include=desktop-keyin-parity-v1.js --include=stock-quantity-picker.js "$root/inventory-v2-prep/frontend/remaining-stock-patches/big-brother-stock-managemenet.patch")
python3 inventory-v2-prep/tests/stock-browser.py "$work"
