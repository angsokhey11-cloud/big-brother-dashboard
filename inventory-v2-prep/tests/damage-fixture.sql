-- Extend synthetic legacy schema after swap fixture. No production data.
alter table public.stock_activity add column damage_source text,add column damage_clearance_type text,add column client_id text,add column client_name_snapshot text;
alter table public.stock_damage_inventory_writeoffs add column clearance_movement_id text,add column product_name_snapshot text,add column unit_snapshot text,add column unit_cost numeric,add column reference_no text,add column note text,add column created_by uuid;
alter table public.stock_damage_inventory_writeoffs add unique(clearance_transaction_id);
alter table public.expenses add column expense_date date,add column expense_type text,add column expense_category_id text,add column payee_id text,add column payee_name_snapshot text,add column description text,add column due_date date,add column note text;
create table public.expense_categories(expense_category_id text primary key,category_name text,active boolean);
create table public.clients(client_id text primary key,client_name text,status text);
create table public.stock_damage_clearance_types(type_code text primary key,label text,active boolean);
create table public.stock_damage_clear_allocations(allocation_id bigint generated always as identity primary key,
 damage_transaction_id text,damage_movement_id text,clear_transaction_id text,clear_movement_id text,product_code text,clearance_type text,allocated_qty numeric,
 unique(damage_transaction_id,clear_transaction_id));
create table public.stock_damage_exchange_items(exchange_item_id bigint generated always as identity primary key,clearance_movement_id text,clearance_transaction_id text unique,clearance_date date,
 product_code text,product_name_snapshot text,unit_snapshot text,exchange_qty numeric,received_qty numeric,unit_cost numeric,exchange_value numeric,status text,client_id text,client_name_snapshot text,exchange_document_no text,reference_no text,note text,created_by uuid,updated_at timestamptz);
create table public.stock_damage_recovery_items(recovery_item_id bigint generated always as identity primary key,clearance_movement_id text,clearance_transaction_id text unique,clearance_date date,
 product_code text,product_name_snapshot text,unit_snapshot text,recovery_qty numeric,unit_cost numeric,recovery_value numeric,recovered_amount_usd numeric,currency text,status text,client_id text,client_name_snapshot text,recovery_document_no text,reference_no text,note text,created_by uuid);
create function public.bb_stock_default_warehouse_internal() returns text language sql stable as $$select 'P'::text$$;
create function public.bb_is_admin() returns boolean language sql stable as $$select auth.uid()='00000000-0000-0000-0000-000000000001'::uuid$$;
create table public.product_groups(group_code text primary key,group_name text);
create table public.product_group_mapping(product_code text,group_code text,use_group boolean,status text);
create table public.client_products(client_id text,product_code text,active boolean);
create sequence public.bb_flow_ex_seq;
create sequence public.bb_flow_rts_seq;
