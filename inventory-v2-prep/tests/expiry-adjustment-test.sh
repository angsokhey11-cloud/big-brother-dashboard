#!/usr/bin/env bash
set -euo pipefail
test "${PGDATABASE:-}" = inventory_test
psql -v ON_ERROR_STOP=1 <<'SQL'
create table public.bb_audit_log(audit_id bigint generated always as identity primary key,actor_user_id uuid,actor_staff_id text,module text,action text,record_type text,record_id text,reference_no text,reason text,before_state jsonb,after_state jsonb,metadata jsonb);
SQL
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/expiry-adjustment.sql
psql -v ON_ERROR_STOP=1 -f inventory-v2-prep/tests/expiry-adjustment-test.sql
test "$(psql -Atc 'select count(*) from public.bb_audit_log')" = 0
