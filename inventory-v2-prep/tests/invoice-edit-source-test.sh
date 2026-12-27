#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
# Verify exact pg_get_functiondef + patch anchors; fixture does not pretend to
# reproduce the full invoice/registered-wallet schema.
{
 echo "set check_function_bodies=off;"
 for name in bb_sales_history_update_invoice bb_sales_history_update_invoice_core_access_v1 bb_stock_invoice_line_after_insert bb_stock_invoice_line_source_aware_after_insert bb_invoice_reversal_direct_source_balance_v2_internal bb_invoice_reversal_batch_source_balance_v1_internal; do
 printf "do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 inventory-v2-prep/tests/snapshot-$name.sql)"
 done
 cat inventory-v2-prep/patch-invoice-edit.sql
 cat <<'SQL'
do $$declare d text:=pg_get_functiondef('public.bb_sales_history_update_invoice_core_access_v1(jsonb)'::regprocedure);begin
 if md5(pg_get_functiondef('public.bb_sales_history_update_invoice(jsonb)'::regprocedure))<>'7ab0879af3a660d0b6d42fd2e9ed2020'
 or strpos(d,'bb_inventory_v2.correct_invoice_stock')=0
 or strpos(d,'Original sale stock rows.')=0
 or strpos(d,'and not (select enabled from bb_inventory_v2.control where singleton)')=0
 then raise exception 'Invoice editor protections missing';end if;
end$$;
SQL
} | psql -v ON_ERROR_STOP=1
