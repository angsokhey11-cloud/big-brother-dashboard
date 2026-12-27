#!/usr/bin/env bash
set -euo pipefail
# Only the ephemeral service in the isolated accounting job.
test "${GITHUB_ACTIONS:-}" = true
test "${PGDATABASE:-}" = inventory_test
test "${PGHOST:-}" = localhost
test "${GITHUB_REF:-}" = refs/heads/inventory-v2-prep
source_db=inventory_bridge_concurrency
target_db=inventory_recovery
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
# Use the server's matching client utilities, never a production endpoint.
docker exec "$POSTGRES_SERVICE" pg_dump -U postgres -Fc "$source_db" > "$scratch/ledger.dump"
createdb "$target_db"
docker exec -i "$POSTGRES_SERVICE" pg_restore -U postgres -d "$target_db" --exit-on-error --single-transaction < "$scratch/ledger.dump"
for database in "$source_db" "$target_db"; do
 psql -XAt -v ON_ERROR_STOP=1 -d "$database" > "$scratch/$database" <<'SQL'
select format('select %L, coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text), ''[]'') from %I.%I t;',schemaname||'.'||tablename,schemaname,tablename)
from pg_tables where schemaname in ('public','bb_inventory_v2','auth') order by schemaname,tablename
\gexec
select n.nspname,p.proname,md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','bb_inventory_v2','auth') order by 1,2,3;
select tgname,tgenabled,pg_get_triggerdef(oid) from pg_trigger where not tgisinternal order by 1,3;
SQL
done
cmp "$scratch/$source_db" "$scratch/$target_db"
psql -X -v ON_ERROR_STOP=1 -d "$target_db" <<'SQL'
select bb_inventory_v2.assert_balanced();
do $$begin
 if (select sum(qty) from bb_inventory_v2.pool) is distinct from 1
 or (select sum(cogs_usd) from bb_inventory_v2.event) is distinct from 8
 or has_schema_privilege('authenticated','bb_inventory_v2','USAGE')
 or has_schema_privilege('anon','bb_inventory_v2','USAGE')
 then raise exception 'Restore integrity failure';end if;
 begin
  delete from bb_inventory_v2.event;
  raise exception 'Immutable guard missing';
 exception when others then if sqlerrm not like 'Inventory postings are append-only%' then raise;end if;end;
end $$;
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.invoice_lines values('resume','resume');
insert into public.sales_stock_sync values('resume','resume');
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,from_location_code,movement_id,movement_type,from_bucket,to_bucket,client_request_id)
values('resume','2027-01-03','RACE',1,'P','P','resume','DIRECT_SALE','WAREHOUSE_GOOD','EXTERNAL','INVOICE:resume');
commit;
select bb_inventory_v2.assert_balanced();
do $$begin
 if (select sum(qty) from bb_inventory_v2.pool) is distinct from 0
 or (select sum(value_usd) from bb_inventory_v2.pool) is distinct from 0
 or (select sum(cogs_usd) from bb_inventory_v2.event) is distinct from 10
 then raise exception 'Post-restore sale did not reconcile';end if;
end $$;
SQL
test "$(psql -XAt -d "$source_db" -c 'select sum(qty)=1 from bb_inventory_v2.pool')" = t
echo 'PASS backup, atomic restore, ledger comparison, immutable history and resumed invoice'
