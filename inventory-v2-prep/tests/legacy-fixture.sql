-- Synthetic schema excerpt matching live column names/types used by the
-- adapters. No production records. This is not the full Supabase schema.
create schema auth;
create function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create function public.bb_is_active_user() returns boolean language sql stable as $$
 select auth.uid()='00000000-0000-0000-0000-000000000001'::uuid
$$;
create function public.bb_has_location_access(text) returns boolean language sql stable as $$ select $1='P' $$;
create table public.stock_activity (
 transaction_id text primary key,
 batch_id text, activity_date date not null, activity_type text,
 product_code text not null, qty numeric not null,
 location_code text,from_location_code text,to_location_code text,
 inventory_controller_staff_id text,inventory_controller_name_snapshot text,
 reference_no text,related_invoice_no text,note text,
 source_created_at timestamptz,movement_id text,flow text,movement_type text,
 from_bucket text,to_bucket text,source_entity_type text,source_id text,
 unit_cost numeric,line_value numeric,purchase_item_id text,expiry_date date,
 client_request_id text,created_at timestamptz not null default now(),updated_at timestamptz not null default now()
);
alter table public.stock_activity enable row level security;
-- Same restrictive RLS shape as observed live. App users have no write policy.
grant select,insert,update,delete on public.stock_activity to authenticated,anon;
create table public.bb_flow_expiry (
 request_id text,line_no integer,movement_id text,product_code text,src text,dst text,
 expiry_date date,qty numeric,actor uuid,document_no text,primary key(request_id,line_no)
);
create table public.sales_stock_sync(invoice_id text primary key,stock_movement_id text);
create table public.invoice_lines(line_id text primary key,invoice_id text);
create table public.sales_returns(return_id text primary key,invoice_id text,line_id text,return_date date);
create table public.expenses(expense_id text primary key,reference_no text,category_name_snapshot text,
 payment_method text,currency text,exchange_rate numeric,amount numeric,amount_usd numeric,paid_amount numeric,balance numeric,status text);
create table public.stock_batch_items(batch_id text,product_code text,purchased_pending_qty_snapshot numeric,zero_cost_pending_qty_snapshot numeric,primary key(batch_id,product_code));
create table public.fixture_warehouse(product_code text primary key,warehouse_good numeric,warehouse_zero_cost numeric);
create function public.bb_stock_product_rows_zero_cost_v1_internal()
returns table(product_code text,warehouse_good numeric,warehouse_zero_cost numeric)
language sql stable as $$ select * from public.fixture_warehouse $$;
-- Stubs distinguish historical daily and monthly policies; real function
-- bodies are deliberately not replaced in production.
create function public.bb_cogs_period_rows_internal(p_start_date date,p_end_date_exclusive date)
returns table(report_date date,location_code text,product_code text,total_sold_qty_gross numeric,total_return_qty numeric,total_sold_qty numeric,cogs_usd numeric)
language sql stable as $$
 select '2026-12-20'::date,'P','SKU',5::numeric,0::numeric,5::numeric,11::numeric
 where p_start_date<='2026-12-20' and p_end_date_exclusive>'2026-12-20'
$$;
create function public.bb_cogs_monthly_rows_v2_internal(p_start_date date,p_end_date_exclusive date)
returns table(location_code text,product_code text,total_sold_qty_gross numeric,total_return_qty numeric,total_sold_qty numeric,cogs_usd numeric)
language sql stable as $$
 select 'P','SKU',5::numeric,0::numeric,5::numeric,13::numeric
 where p_start_date<='2026-12-20' and p_end_date_exclusive>'2026-12-20'
$$;
-- Excerpt of actual legacy writeoff register used by verify_writeoff.
create table public.stock_damage_inventory_writeoffs (
 writeoff_id text primary key,clearance_transaction_id text not null,
 writeoff_date date not null,product_code text not null,
 writeoff_qty numeric,writeoff_value numeric,currency text,status text,expense_id text
);
