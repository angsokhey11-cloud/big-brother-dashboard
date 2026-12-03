begin;
-- Local/Cloud sync parity: deletion is a retained tombstone, not a row removal.
alter table public.physical_stock_reports_v2
 add column deleted_at timestamptz,
 add column deleted_by uuid,
 add column delete_reason text;
alter table public.physical_stock_reports_v2 add constraint physical_stock_report_delete_audit_v2
 check ((deleted_at is null and deleted_by is null and delete_reason is null)
 or (deleted_at is not null and closed_at is not null and deleted_by is not null
 and delete_reason is not null and length(btrim(delete_reason)) between 1 and 2000));
commit;
