#!/usr/bin/env bash
set -euo pipefail
# Dedicated synthetic database, never uses Supabase or production data.
test "${PGDATABASE:-}" = inventory_test
createdb inventory_bridge_concurrency
export PGDATABASE=inventory_bridge_concurrency
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/core.sql >/dev/null
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/legacy-fixture.sql >/dev/null
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/bridge.sql >/dev/null
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/extra.sql >/dev/null
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/reporting.sql >/dev/null
psql -v ON_ERROR_STOP=1 <<'SQL'
select bb_inventory_v2.seed_opening('2027-01-01','CONCURRENCY_FIXTURE',
 '[{"product_code":"RACE","pool_key":"GOOD","qty":5,"value_usd":10}]',
 '[{"product_code":"RACE","pool_key":"GOOD","scope_key":"W:P","expiry_date":"2027-05-01","qty":5}]');
update bb_inventory_v2.control set enabled=true;
SQL
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sale() {
  local id="$1"
  psql -v ON_ERROR_STOP=1 -v id="$id" <<'SQL'
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.invoice_lines values(:'id',:'id');
insert into public.sales_stock_sync values(:'id',:'id');
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,from_location_code,movement_id,movement_type,from_bucket,to_bucket,client_request_id)
values(:'id','2027-01-02','RACE',4,'P','P',:'id','DIRECT_SALE','WAREHOUSE_GOOD','EXTERNAL','INVOICE:'||:'id');
commit;
SQL
}
# Hold the real SKU lock in a separate session. A timed-out legacy
# invoice must disappear completely before retrying its original ID.
PGAPPNAME=inventory_v2_lock_holder psql -v ON_ERROR_STOP=1 >"$tmp/holder" <<'SQL' &
begin;
select pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:RACE',0));
select pg_sleep(4);
rollback;
SQL
holder=$!
ready=f
for i in {1..60}; do
  ready=$(psql -Atc "select exists(select from pg_locks l join pg_stat_activity a using(pid) where a.application_name='inventory_v2_lock_holder' and l.locktype='advisory' and l.granted)")
  if [[ $ready == t ]]; then break;fi
  sleep 0.05
done
test "$ready" = t
if PGOPTIONS='-c lock_timeout=250ms' sale race1 >"$tmp/timeout" 2>&1; then
  echo 'Contended invoice committed unexpectedly'; exit 1
fi
grep -q 'lock timeout' "$tmp/timeout" || { cat "$tmp/timeout"; exit 1; }
for table in public.invoice_lines public.sales_stock_sync public.stock_activity bb_inventory_v2.bridge_row bb_inventory_v2.event; do
  test "$(psql -Atc "select count(*) from $table")" = 0
done
test "$(psql -Atc "select qty from bb_inventory_v2.pool where product_code='RACE'")" = 5.000000
wait "$holder"
echo 'PASS actual SKU contention, transaction timeout and zero partial invoice rows'
set +e
sale race1 >"$tmp/a" 2>&1 & a=$!
sale race2 >"$tmp/b" 2>&1 & b=$!
wait "$a"; sa=$?
wait "$b"; sb=$?
set -e
if [[ $sa == 0 && $sb != 0 ]]; then grep -q 'Insufficient eligible expiry quantity' "$tmp/b"
elif [[ $sb == 0 && $sa != 0 ]]; then grep -q 'Insufficient eligible expiry quantity' "$tmp/a"
else cat "$tmp/a" "$tmp/b"; exit 1; fi
# The losing transaction's invoice line, sync, legacy stock row, V2 row
# and entire accounting posting are all rolled back by the deferred guard.
for table in public.invoice_lines public.sales_stock_sync public.stock_activity bb_inventory_v2.bridge_row bb_inventory_v2.event; do
  test "$(psql -Atc "select count(*) from $table")" = 1
done
test "$(psql -Atc "select qty from bb_inventory_v2.pool where product_code='RACE'")" = 1.000000
test "$(psql -Atc "select sum(cogs_usd) from bb_inventory_v2.event")" = 8.000000
if psql -v ON_ERROR_STOP=1 >"$tmp/unsupported" 2>&1 <<'SQL'
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.expenses values('bad-expense','bad','Example','Inventory','USD',1,1,1,1,0,'PAID');
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,movement_id,movement_type)
values('bad','2027-01-03','RACE',1,'P','bad','STOCK_ADJUSTMENT');
commit;
SQL
then echo 'Unsupported movement committed unexpectedly'; exit 1;fi
grep -q 'does not support' "$tmp/unsupported"
test "$(psql -Atc 'select count(*) from public.expenses')" = 0
test "$(psql -Atc 'select count(*) from public.stock_activity')" = 1
psql -v ON_ERROR_STOP=1 -c 'select bb_inventory_v2.assert_balanced()'
echo 'PASS deferred legacy invoice oversell rollback and linked financial transaction rollback'
