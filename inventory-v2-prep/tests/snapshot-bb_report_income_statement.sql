CREATE OR REPLACE FUNCTION public.bb_report_income_statement(p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_sales jsonb;
  v_cogs jsonb;
  v_exp jsonb;

  v_total_sale numeric:=0;
  v_returns numeric:=0;
  v_net_sales numeric:=0;
  v_cogs_usd numeric:=0;
  v_gross_profit numeric:=0;
  v_opex numeric:=0;
  v_after_opex numeric:=0;
  v_nonop numeric:=0;
  v_after_nonop numeric:=0;

  v_fx_gain numeric:=0;
  v_fx_loss numeric:=0;
  v_fx_net numeric:=0;
  v_after_fx numeric:=0;
  v_fx_entries jsonb:='[]'::jsonb;

  v_capex numeric:=0;
  v_net_income numeric:=0;
  v_withdrawal numeric:=0;
  v_retained numeric:=0;

  v_start date;
  v_end date;
begin
  if not public.bb_is_active_user() then
    raise exception 'BIG BROTHER access denied';
  end if;

  if not public.bb_is_admin()
     and not (
       public.bb_has_module_access('expenses','view')
       and public.bb_has_module_access('daily_sale_summary','view')
     ) then
    raise exception 'Income Statement access denied';
  end if;

  if p_year<2000 or p_month<1 or p_month>12 then
    raise exception 'Invalid report month';
  end if;

  v_start:=make_date(p_year,p_month,1);
  v_end:=(v_start+interval '1 month')::date;

  v_sales:=public.bb_report_monthly_sales(p_year,p_month);
  v_cogs:=public.bb_cogs_monthly_report(p_year,p_month);
  v_exp:=public.bb_expense_monthly_report(p_year,p_month,false);

  v_total_sale:=coalesce((v_sales#>>'{totals,grossSalesUSD}')::numeric,0);
  v_returns:=coalesce((v_sales#>>'{totals,returnsUSD}')::numeric,0);
  v_net_sales:=v_total_sale-v_returns;

  v_cogs_usd:=coalesce((v_cogs#>>'{totals,totalMonthlyCOGSUSD}')::numeric,0);
  v_gross_profit:=v_net_sales-v_cogs_usd;

  v_opex:=coalesce((v_exp#>>'{totals,operatingExpenseUSD}')::numeric,0);
  v_after_opex:=v_gross_profit-v_opex;

  v_nonop:=coalesce((v_exp#>>'{totals,nonOperatingExpenseUSD}')::numeric,0);
  v_after_nonop:=v_after_opex-v_nonop;

  select
    coalesce(sum(exchange_gain_usd),0),
    coalesce(sum(exchange_loss_usd),0),
    coalesce(jsonb_agg(jsonb_build_object(
      'fxId',fx_id,
      'date',(realized_at at time zone 'Asia/Phnom_Penh')::date::text,
      'depositId',deposit_id,
      'khrAmount',khr_amount,
      'vaultAverageRate',vault_average_rate,
      'depositRate',deposit_rate,
      'carryingValueUSD',carrying_value_usd,
      'depositValueUSD',deposit_value_usd,
      'exchangeGainUSD',exchange_gain_usd,
      'exchangeLossUSD',exchange_loss_usd,
      'netGainLossUSD',net_gain_loss_usd,
      'bankAccount',coalesce(bank_account,''),
      'transactionId',coalesce(transaction_id,'')
    ) order by realized_at,fx_id),'[]'::jsonb)
  into v_fx_gain,v_fx_loss,v_fx_entries
  from public.vault_exchange_realizations
  where (realized_at at time zone 'Asia/Phnom_Penh')::date>=v_start
    and (realized_at at time zone 'Asia/Phnom_Penh')::date<v_end;

  v_fx_net:=v_fx_gain-v_fx_loss;
  v_after_fx:=v_after_nonop+v_fx_net;

  v_capex:=coalesce((v_exp#>>'{totals,capitalExpenseUSD}')::numeric,0);
  v_net_income:=v_after_fx-v_capex;

  v_withdrawal:=coalesce((v_exp#>>'{totals,withdrawalUSD}')::numeric,0);
  v_retained:=v_net_income-v_withdrawal;

  return jsonb_build_object(
    'success',true,
    'version','MONTHLY-INCOME-STATEMENT-V3-VAULT-FX',
    'year',p_year,
    'month',p_month,
    'periodLabel',v_sales->>'periodLabel',
    'currency','USD',

    'statement',jsonb_build_object(
      'grossSalesUSD',round(v_total_sale,2),
      'totalSalesUSD',round(v_total_sale,2),
      'salesReturnsUSD',round(v_returns,2),
      'netSalesUSD',round(v_net_sales,2),
      'cogsUSD',round(v_cogs_usd,2),
      'grossProfitUSD',round(v_gross_profit,2),

      'operatingExpenseUSD',round(v_opex,2),
      'incomeAfterOperatingExpenseUSD',round(v_after_opex,2),
      'operatingProfitUSD',round(v_after_opex,2),

      'nonOperatingExpenseUSD',round(v_nonop,2),
      'incomeAfterNonOperatingExpenseUSD',round(v_after_nonop,2),

      'exchangeGainUSD',round(v_fx_gain,2),
      'exchangeLossUSD',round(v_fx_loss,2),
      'netExchangeGainLossUSD',round(v_fx_net,2),
      'incomeAfterExchangeUSD',round(v_after_fx,2),

      'capitalExpenseUSD',round(v_capex,2),
      'netIncomeUSD',round(v_net_income,2),
      'netProfitUSD',round(v_net_income,2),

      'withdrawalUSD',round(v_withdrawal,2),
      'retainedEarningsUSD',round(v_retained,2)
    ),

    'exchangeSection',jsonb_build_object(
      'exchangeGainUSD',round(v_fx_gain,2),
      'exchangeLossUSD',round(v_fx_loss,2),
      'netExchangeGainLossUSD',round(v_fx_net,2),
      'entries',v_fx_entries
    ),

    'salesLocations',coalesce(v_sales->'locations','[]'::jsonb),
    'expenseSections',coalesce(v_exp->'sections','[]'::jsonb),
    'withdrawalSection',coalesce(v_exp->'withdrawalSection','{}'::jsonb),
    'withdrawals',coalesce(v_exp->'withdrawals','[]'::jsonb),
    'cogsDataQuality',coalesce(v_cogs->'dataQuality','{}'::jsonb),

    'exchangeTreatment','REALIZED_VAULT_KHR_WEIGHTED_AVERAGE_VS_DEPOSIT_RATE',
    'capitalExpenseTreatment','FULL_AMOUNT_REDUCES_NET_INCOME_NO_DEPRECIATION',
    'withdrawalTreatment','EQUITY_WITHDRAWAL_EXCLUDED_FROM_EXPENSES_AND_DEDUCTED_AFTER_NET_INCOME',
    'retainedEarningsRule','CURRENT_PERIOD_NET_INCOME_LESS_PAID_WITHDRAWALS',

    'generatedAt',
      to_char(
        current_timestamp at time zone 'Asia/Phnom_Penh',
        'YYYY-MM-DD HH24:MI:SS'
      )
  );
end;
$function$
