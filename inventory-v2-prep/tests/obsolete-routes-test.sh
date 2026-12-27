#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
for name in bb_stock_clear_damaged bb_stock_clear_damaged_sources_v1; do
 printf "set check_function_bodies=off; do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 inventory-v2-prep/tests/snapshot-$name.sql)" | psql -v ON_ERROR_STOP=1 >/dev/null
done
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/patch-obsolete-routes.sql
psql -v ON_ERROR_STOP=1 <<'SQL'
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select bb_inventory_v2.seed_opening(current_date-1,'OBSOLETE_FIXTURE','[]','[]');
update bb_inventory_v2.control set enabled=true;
do $$begin
 begin perform public.bb_stock_clear_damaged('{}');raise exception 'MISSED';exception when others then if sqlerrm not like '%current Damage Clearance workflow%' then raise;end if;end;
 begin perform public.bb_stock_clear_damaged_sources_v1('{}');raise exception 'MISSED';exception when others then if sqlerrm not like '%current Damage Clearance workflow%' then raise;end if;end;
end$$;
rollback;
SQL
