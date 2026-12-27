#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/recovery-fixture.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/recovery-adapter.sql
printf "set check_function_bodies=off; do \$\$ begin execute convert_from(decode('%s','base64'),'UTF8'); end \$\$;\n" "$(base64 -w0 inventory-v2-prep/tests/snapshot-bb_stock_damage_record_recovery_payment.sql)" | psql -v ON_ERROR_STOP=1 >/dev/null
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/patch-recovery.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/recovery-rpc-test.sql
test "$(psql -Atc 'select count(*) from public.stock_damage_recovery_payments')" = 0
test "$(psql -Atc 'select count(*) from bb_inventory_v2.recovery_payment_link')" = 0
echo 'PASS actual supplier recovery payment RPC, dual currency, exact residual, retry and rollback'
