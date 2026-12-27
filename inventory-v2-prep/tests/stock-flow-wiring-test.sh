#!/usr/bin/env bash
set -euo pipefail
root="$(pwd)"
bundle="$root/inventory-v2-prep/frontend/stock-flow-patches"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp "$root"/inventory-v2-prep/tests/stock-flow-source/*.js "$work/"
verify() {
  node - "$bundle/manifest.json" "$work" "$1" <<'JS'
const fs=require('fs'),path=require('path'),cp=require('child_process'),assert=require('assert/strict');
const [manifest,dir,phase]=process.argv.slice(2);
for(const e of JSON.parse(fs.readFileSync(manifest))){
 if(!e.path.endsWith('.js'))continue;
 const expected=e[phase+'Blob'];
 const file=path.join(dir,e.path);
 if(expected===null){assert.ok(!fs.existsSync(file));continue}
 assert.equal(cp.execFileSync('git',['hash-object',file],{encoding:'utf8'}).trim(),expected,e.path);
}
JS
}
verify before
(cd "$work"; git apply --check --include=stock-flow.js --include=expiry-lots.js "$bundle/big-brother-stock-managemenet.patch"; git apply --include=stock-flow.js --include=expiry-lots.js "$bundle/big-brother-stock-managemenet.patch")
cp "$bundle/stock-flow-contract.js" "$work/"
verify after
for file in "$work"/*.js; do node --check "$file"; done
node inventory-v2-prep/tests/stock-flow-wiring-test.mjs "$work"
