alter table public.products add column if not exists category text,add column if not exists barcode text;
alter table public.staff add column if not exists staff_code text,add column if not exists position text;
alter table public.stock_batches add column if not exists batch_date date,add column if not exists note text,
 add column if not exists cleared_at timestamptz,add column if not exists closed_at timestamptz,
 add column if not exists closed_by_staff_id text,add column if not exists closed_by_name_snapshot text;
create table if not exists public.stock_cutover_state(state_id text primary key,revision bigint);
insert into public.stock_cutover_state values('MAIN',1) on conflict do nothing;
create table if not exists public.invoices(invoice_id text primary key,invoice_no text,invoice_date date,customer_name_snapshot text,currency text,grand_total numeric,batch_id text);
create view public.v_invoice_stock_sales as select null::text invoice_id,null::text product_code,null::numeric qty where false;
