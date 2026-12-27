#!/usr/bin/env bash
set -euo pipefail
root="$(pwd)/inventory-v2-prep"
tmp="$(mktemp -d)";trap 'rm -rf "$tmp"' EXIT
mgmt="$tmp/big-brother-stock-managemenet";plan="$tmp/big-brother-stock-allocation"
mkdir -p "$mgmt" "$plan"
cp "$root/tests/quantity-picker-source/"{index,mobile}.html "$mgmt/"
cp "$root/tests/prefill-source/"*.js "$mgmt/"
cp "$root/tests/prefill-source/batch-transfer.html" "$plan/"
cp "$root/tests/stock-flow-source/expiry-lots.js" "$mgmt/"
(cd "$mgmt";git apply --include=expiry-lots.js "$root/frontend/stock-flow-patches/big-brother-stock-managemenet.patch")
for layer in quantity-picker-patches remaining-stock-patches; do
 (cd "$mgmt"; git apply --include=index.html --include=mobile.html "$root/frontend/$layer/big-brother-stock-managemenet.patch")
done
bundle="$root/frontend/prefill-patches"
verify(){
 node - "$bundle/manifest.json" "$tmp" "$1" <<'JS'
const fs=require('fs'),path=require('path'),cp=require('child_process'),assert=require('assert/strict');
const [manifest,dir,phase]=process.argv.slice(2);
for(const e of JSON.parse(fs.readFileSync(manifest))){
 const f=path.join(dir,e.repository.split('/').pop(),e.path),expected=e[phase+'Blob'];
 assert.equal(fs.existsSync(f)?cp.execFileSync('git',['hash-object',f],{encoding:'utf8'}).trim():null,expected,e.path);
}
JS
}
verify before
(cd "$mgmt";git apply --check "$bundle/big-brother-stock-managemenet.patch";git apply "$bundle/big-brother-stock-managemenet.patch")
(cd "$plan";git apply --check "$bundle/big-brother-stock-allocation.patch";git apply "$bundle/big-brother-stock-allocation.patch")
cp "$bundle/unified-prefill.js" "$mgmt/"
verify after
node "$root/tests/prefill-test.mjs" "$tmp"
