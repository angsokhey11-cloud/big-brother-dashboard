#!/usr/bin/env bash
set -euo pipefail
root="$(pwd)/inventory-v2-prep"
tmp="$(mktemp -d)";trap 'rm -rf "$tmp"' EXIT
cp "$root/tests/held-damage-source/report-damage.html" "$tmp/"
cp "$root/tests/stock-flow-source/stock-flow.js" "$tmp/"
cd "$tmp"
for layer in stock-loan-patches stock-flow-patches quantity-picker-patches remaining-stock-patches batch-editor-patches purchase-variance-patches; do
 if [ -f "$root/frontend/$layer/big-brother-stock-managemenet.patch" ]; then git apply --include=stock-flow.js "$root/frontend/$layer/big-brother-stock-managemenet.patch";fi
done
for repo in big-brother-sales-support big-brother-stock-managemenet; do git apply --check "$root/frontend/held-damage-patches/$repo.patch";git apply "$root/frontend/held-damage-patches/$repo.patch";done
node "$root/tests/held-damage-ui-test.mjs" "$tmp"
