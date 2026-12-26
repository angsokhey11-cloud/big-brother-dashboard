#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
# These four exact read-only live catalog definition snapshots contain
# function source only, no production rows. Preserve CRLF and every byte to
# test the same MD5 lease as the staging patch. Missing surrounding business
# functions are intentionally NOT faked for end-to-end writes.
psql -v ON_ERROR_STOP=1 <<'SQL'
create table public.staff(staff_id text primary key,staff_name text,status text);
create table public.stock_batches(batch_id text primary key,location_code text,status text);
create table public.products(product_code text primary key);
create table public.stock_movement_requests(request_id text primary key,movement_id text,response_payload jsonb,created_by uuid);
create function public.bb_actor_staff_id() returns text language sql stable as $$select 'STAFF-FIXTURE'::text$$;
create function public.bb_stock_keyin_route_access(text) returns boolean language sql stable as $$select $1 in ('view','create')$$;
SQL
for file in inventory-v2-prep/tests/source-*.sql; do
  # Exact source is executed only against the isolated test database. Turn
  # off body checking because this excerpt intentionally lacks the rest of
  # the hundreds of real legacy schema functions and relations.
  printf "set check_function_bodies=off; do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 "$file")" |
    psql -v ON_ERROR_STOP=1 >/dev/null
done
psql -v ON_ERROR_STOP=1 -c 'set check_function_bodies=off;' -f inventory-v2-prep/patch-legacy.sql
# Actual patched read RPCs called with the synthetic actor/location tables.
psql -v ON_ERROR_STOP=1 <<'SQL'
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.staff values('STAFF-FIXTURE','Fixture staff','Active');
insert into public.stock_batches values('A','P','Open');
insert into public.stock_batch_items values('A','SKU',1,1);
insert into public.bb_flow_expiry values('legacy-expiry',1,'opening','SKU',null,'B:A','2027-04-01',2,auth.uid(),null);
do $$declare j jsonb; begin
 j:=public.bb_flow_context('B:A');
 if j->>'inventoryCostVersion'<>'1' or j->'dates'->'SKU'->>0<>'2027-04-01' then raise exception 'Disabled context changed';end if;
 j:=public.bb_flow_plan_lots('B:A');
 if j->'SKU'->'lots'->0->>'expiryDate'<>'2027-04-01' then raise exception 'Disabled plan changed';end if;
end$$;
select bb_inventory_v2.seed_opening('2027-01-01','PATCH_FIXTURE','[{"product_code":"SKU","pool_key":"GOOD","qty":2,"value_usd":4}]','[{"product_code":"SKU","pool_key":"GOOD","scope_key":"B:A","expiry_date":"2027-05-01","qty":2}]');
update bb_inventory_v2.control set enabled=true;
do $$declare j jsonb;begin
 j:=public.bb_flow_context('B:A');
 if j->>'inventoryCostVersion'<>'2' or j->'dates'->'SKU'->>0<>'2027-05-01' then raise exception 'Patched context is not canonical';end if;
 j:=public.bb_flow_plan_lots('B:A');
 if j->'SKU'->>'inventoryCostVersion'<>'2' or j->'SKU'->'lots'->0->>'expiryDate'<>'2027-05-01' then raise exception 'Patched plan is not canonical';end if;
 if position('bb_inventory_v2.unified_flow_payload' in pg_get_functiondef('public.bb_flow_save(jsonb)'::regprocedure))=0 then raise exception 'Flow source patch missing';end if;
 if position('bb_inventory_v2.verify_allowance' in pg_get_functiondef('public.bb_stock_save_warehouse_out_internal(jsonb,text)'::regprocedure))=0 then raise exception 'Allowance source patch missing';end if;
 begin
  perform public.bb_flow_context('W:UNASSIGNED');
  raise exception 'UNAUTHORIZED LOCATION ACCEPTED';
 exception when others then if sqlerrm not like '%Location access denied%' then raise;end if;end;
end$$;
rollback;
SQL
echo 'PASS exact source patch application and actual gated read RPCs; writes still require complete-schema test'
