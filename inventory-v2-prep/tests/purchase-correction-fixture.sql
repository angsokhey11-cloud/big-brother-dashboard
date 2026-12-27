-- Excerpt used by actual purchase editor RPCs. Synthetic, never production.
create table public.purchases(
 purchase_id text primary key,status text,purchase_fx jsonb,rounding_adjustment numeric default 0,
 original_calculated_total numeric,amount_paid numeric default 0,payable numeric,payment_status text,
 purchase_date date,client_invoice_number text,purchaser_staff_id text,purchaser_name_snapshot text,
 payment_term text,note text,subtotal numeric,discount numeric,grand_total numeric,client_id text,
 due_usd numeric,due_khr numeric,adjustment_reason text,updated_at timestamptz default now()
);
create table public.purchase_items(
 purchase_item_id text primary key,purchase_id text,line_no integer,client_id text,product_code text,
 product_name_snapshot text,qty numeric,promotion_qty numeric,unit_snapshot text,unit_price numeric,
 amount numeric,allocated_discount numeric,inventory_cost_amount numeric,effective_unit_cost numeric,
 source_currency text,source_price numeric
);
create table public.stock_purchase_receipt_baseline(purchase_item_id text primary key,received_qty numeric);
