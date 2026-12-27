#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
{
 echo 'set check_function_bodies=off; create schema if not exists private;'
 for f in inventory-v2-prep/tests/snapshot-bb_sales_history_cancel_invoice_v1.sql inventory-v2-prep/tests/snapshot-bb_invoice_cancel_impact_v1.sql; do
  printf "do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 "$f")"
 done
 cat inventory-v2-prep/patch-invoice-cancel.sql
 cat <<'SQL'
do $$declare d text:=pg_get_functiondef('private.bb_invoice_cancel_impact_v1(text)'::regprocedure);begin
 if strpos(d,'active_sale_rows(s.stock_movement_id) a and')>0
 or strpos(d,'active_sale_rows(s.stock_movement_id) a where')=0 then
  raise exception 'Patched cancellation preview has an invalid filter';
 end if;
 if strpos(pg_get_functiondef('public.bb_sales_history_cancel_invoice_v1(text,text,text,text)'::regprocedure),'to_jsonb(correction_row)')=0 then
  raise exception 'Cancellation archive must not use an ambiguous record alias';
 end if;
end$$;
SQL
} | psql -v ON_ERROR_STOP=1
