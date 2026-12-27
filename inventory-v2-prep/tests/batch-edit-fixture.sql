-- Extend synthetic schema after previous full isolated test suite.
alter table public.products add column if not exists sort_order integer;
alter table public.stock_batches add column if not exists selling_date_from date,add column if not exists selling_date_to date;
create table if not exists public.app_users(user_id uuid primary key,staff_id text,active boolean);
create table public.stock_batch_edit_audit(edit_id bigint generated always as identity primary key,request_id text unique,batch_id text,reason text,
 edited_by_user_id uuid,edited_by_staff_id text,edited_by_name text,before_payload jsonb,after_payload jsonb);
-- Verify the patched real editor against synthetic legacy movement data,
-- rather than a frozen fixture_warehouse snapshot, so successive reads update.
create or replace function public.bb_stock_product_rows_zero_cost_v1_internal()
returns table(product_code text,warehouse_good numeric,warehouse_zero_cost numeric) language sql stable as $$
 select a.product_code,coalesce(sum(case when a.to_bucket='WAREHOUSE_GOOD' then a.qty else 0 end-case when a.from_bucket='WAREHOUSE_GOOD' then a.qty else 0 end),0),
 coalesce(sum(case when a.to_bucket='WAREHOUSE_ZERO_COST' then a.qty else 0 end-case when a.from_bucket='WAREHOUSE_ZERO_COST' then a.qty else 0 end),0)
 from public.stock_activity a group by a.product_code
$$;
create function public.bb_stock_warehouse_purchased_qty_internal(text) returns numeric language sql stable as $$
 select coalesce((select warehouse_good from public.bb_stock_product_rows_zero_cost_v1_internal() where product_code=$1),0)
$$;
create function public.bb_stock_warehouse_zero_cost_qty_internal(text) returns numeric language sql stable as $$
 select coalesce((select warehouse_zero_cost from public.bb_stock_product_rows_zero_cost_v1_internal() where product_code=$1),0)
$$;
create function public.bb_stock_balance_zero_cost_v1_internal() returns table(product_code text,warehouse_purchased numeric,warehouse_zero_cost numeric) language sql stable as $$
 select product_code,warehouse_good,warehouse_zero_cost from public.bb_stock_product_rows_zero_cost_v1_internal()
$$;
