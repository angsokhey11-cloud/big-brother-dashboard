alter table public.stock_damage_recovery_items add column updated_at timestamptz;
create table public.stock_damage_recovery_payments(recovery_payment_id text primary key,recovery_item_id bigint,payment_date date,currency text,exchange_rate numeric,payment_amount numeric,payment_amount_usd numeric,payment_method text,reference_no text,note text,created_by uuid);
create function public.bb_has_module_access(text,text) returns boolean language sql stable as $$select $1='expenses' and $2='edit' and auth.uid()='00000000-0000-0000-0000-000000000001'::uuid$$;
