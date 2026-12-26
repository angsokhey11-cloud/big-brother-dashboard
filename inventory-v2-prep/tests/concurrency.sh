#!/usr/bin/env bash
set -euo pipefail
# Separate synthetic database. Only run inside the isolated CI service.
test "${PGDATABASE:-}" = inventory_test
createdb inventory_concurrency
export PGDATABASE=inventory_concurrency
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/core.sql >/dev/null
psql -v ON_ERROR_STOP=1 <<'SQL'
select bb_inventory_v2.seed_opening('2026-12-01','SYNTHETIC_CONCURRENCY','[{"product_code":"RACE","pool_key":"GOOD","qty":5,"value_usd":5},{"product_code":"RETRY","pool_key":"GOOD","qty":5,"value_usd":5}]','[{"product_code":"RACE","pool_key":"GOOD","scope_key":"W:PP","qty":5},{"product_code":"RETRY","pool_key":"GOOD","scope_key":"W:PP","qty":5}]');
update bb_inventory_v2.control set enabled=true;
SQL
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Two different documents compete for the same five units; only one can post.
set +e
psql -v ON_ERROR_STOP=1 -c "select (bb_inventory_v2.post('compete1','SALE','RACE','2026-12-01','CI','INV-A',4,'W:PP')).event_id" >"$tmp/a" 2>&1 &
a=$!
psql -v ON_ERROR_STOP=1 -c "select (bb_inventory_v2.post('compete2','SALE','RACE','2026-12-01','CI','INV-B',4,'W:PP')).event_id" >"$tmp/b" 2>&1 &
b=$!
wait "$a"; sa=$?
wait "$b"; sb=$?
set -e
if [[ $sa == 0 && $sb != 0 ]]; then grep -q 'Insufficient inventory pool' "$tmp/b"
elif [[ $sb == 0 && $sa != 0 ]]; then grep -q 'Insufficient inventory pool' "$tmp/a"
else cat "$tmp/a" "$tmp/b"; exit 1; fi
test "$(psql -Atc "select qty from bb_inventory_v2.pool where product_code='RACE'")" = "1.000000"
test "$(psql -Atc "select count(*) from bb_inventory_v2.event where product_code='RACE'")" = 1
# Two concurrent retries of the same request both return one original event.
for i in 1 2; do
 psql -v ON_ERROR_STOP=1 -c "select (bb_inventory_v2.post('retry','SALE','RETRY','2026-12-01','CI','INV-C',3,'W:PP')).event_id" >"$tmp/retry$i" 2>&1 &
 if [[ $i == 1 ]]; then a=$!; else b=$!; fi
done
wait "$a"; wait "$b"
test "$(psql -Atc "select qty from bb_inventory_v2.pool where product_code='RETRY'")" = "2.000000"
test "$(psql -Atc "select count(*) from bb_inventory_v2.event where product_code='RETRY'")" = 1
psql -v ON_ERROR_STOP=1 -c 'select bb_inventory_v2.assert_balanced()'
echo 'PASS concurrent oversell prevention and duplicate request idempotency'
