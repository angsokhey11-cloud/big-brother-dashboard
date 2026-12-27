-- Synthetic report dependencies with observed output signatures; no real data.
drop function public.bb_cogs_period_rows_internal(date,date);
drop function public.bb_cogs_monthly_rows_v2_internal(date,date);
create function public.bb_cogs_period_rows_internal(p_start_date date,p_end_date_exclusive date)
returns table(report_date date,location_code text,location_name text,product_code text,product_name text,unit text,
 purchased_sold_qty_gross numeric,zero_cost_sold_qty_gross numeric,total_sold_qty_gross numeric,
 purchased_return_qty numeric,zero_cost_return_qty numeric,total_return_qty numeric,purchased_sold_qty numeric,
 zero_cost_sold_qty numeric,total_sold_qty numeric,cogs_usd numeric,purchased_unit_cost numeric,
 transaction_count integer,missing_cost_row_count integer,missing_cost_qty numeric,unknown_source_row_count integer,
 unknown_source_qty numeric,zero_cost_nonzero_value_row_count integer,zero_cost_nonzero_value_usd numeric)
language sql stable as $$select '2026-12-20'::date,'P','Fixture','SKU','SKU','unit',
 5::numeric,0::numeric,5::numeric,0::numeric,0::numeric,0::numeric,5::numeric,0::numeric,5::numeric,
 11::numeric,2.2::numeric,1,0,0::numeric,0,0::numeric,0,0::numeric
 where p_start_date<='2026-12-20' and p_end_date_exclusive>'2026-12-20'$$;
create function public.bb_cogs_monthly_rows_v2_internal(p_start_date date,p_end_date_exclusive date)
returns table(location_code text,location_name text,product_code text,product_name text,unit text,
 purchased_sold_qty_gross numeric,zero_cost_sold_qty_gross numeric,total_sold_qty_gross numeric,
 purchased_return_qty numeric,zero_cost_return_qty numeric,total_return_qty numeric,purchased_sold_qty numeric,zero_cost_sold_qty numeric,total_sold_qty numeric,
 opening_purchased_qty numeric,opening_purchased_value_usd numeric,purchase_received_qty numeric,purchase_inventory_value_usd numeric,
 monthly_available_purchased_qty numeric,monthly_available_purchased_value_usd numeric,monthly_average_purchased_cost numeric,cogs_usd numeric,
 transaction_count integer,monthly_missing_cost_flag integer,monthly_missing_cost_qty numeric,historical_snapshot_missing_cost_row_count integer,
 historical_snapshot_missing_cost_qty numeric,unknown_source_row_count integer,unknown_source_qty numeric,
 zero_cost_nonzero_value_row_count integer,zero_cost_nonzero_value_usd numeric)
language sql stable as $$select 'P','Fixture','SKU','SKU','unit',5::numeric,0::numeric,5::numeric,
 0::numeric,0::numeric,0::numeric,5::numeric,0::numeric,5::numeric,
 5::numeric,13::numeric,0::numeric,0::numeric,5::numeric,13::numeric,2.6::numeric,13::numeric,
 1,0,0::numeric,0,0::numeric,0,0::numeric,0,0::numeric
 where p_start_date<='2026-12-20' and p_end_date_exclusive>'2026-12-20'$$;
create function public.bb_cogs_monthly_cost_basis_internal(date,date)
returns table(product_code text,monthly_average_purchased_cost numeric)
language sql stable as $$select 'SKU',2.6::numeric$$;
create or replace function public.bb_has_module_access(text,text) returns boolean language sql stable as $$
 select public.bb_is_active_user() and current_setting('bb.fixture.report_access',true) is distinct from 'denied'
$$;
create function public.bb_report_monthly_sales(integer,integer) returns jsonb language sql stable as $$
 select '{"periodLabel":"Fixture month","totals":{"grossSalesUSD":100,"returnsUSD":5},"locations":[]}'::jsonb
$$;
create function public.bb_expense_monthly_report(integer,integer,boolean) returns jsonb language sql stable as $$
 select '{"totals":{"operatingExpenseUSD":10,"nonOperatingExpenseUSD":5,"capitalExpenseUSD":2,"withdrawalUSD":1},"sections":[]}'::jsonb
$$;
create table public.vault_exchange_realizations(fx_id text,realized_at timestamptz,deposit_id text,khr_amount numeric,vault_average_rate numeric,
 deposit_rate numeric,carrying_value_usd numeric,deposit_value_usd numeric,exchange_gain_usd numeric,exchange_loss_usd numeric,
 net_gain_loss_usd numeric,bank_account text,transaction_id text);
