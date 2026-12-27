CREATE OR REPLACE FUNCTION public.bb_cogs_daily_report(p_date date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_locations jsonb;
  v_totals jsonb;
  v_data_quality jsonb;
  v_location_count integer := 0;
  v_product_count integer := 0;
begin
  if not public.bb_is_active_user() then
    raise exception 'BIG BROTHER access denied';
  end if;

  if not (
    public.bb_has_module_access('expenses','view')
    or public.bb_has_module_access('route.cogs-daily','view')
  ) then
    raise exception 'Daily COGS Report view access denied';
  end if;

  if p_date is null then
    raise exception 'Report Date is required';
  end if;

  with rows as (
    select *
    from public.bb_cogs_period_rows_internal(p_date,p_date + 1)
  ),
  locations as (
    select
      r.location_code,
      max(r.location_name) as location_name,
      round(sum(r.purchased_sold_qty),6) as purchased_sold_qty,
      round(sum(r.zero_cost_sold_qty),6) as zero_cost_sold_qty,
      round(sum(r.total_sold_qty),6) as total_sold_qty,
      round(sum(r.cogs_usd),2) as cogs_usd
    from rows r
    group by r.location_code
  )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'locationCode',l.location_code,
        'locationName',l.location_name,
        'purchasedSoldQty',l.purchased_sold_qty,
        'zeroCostSoldQty',l.zero_cost_sold_qty,
        'totalSoldQty',l.total_sold_qty,
        'locationCOGSUSD',l.cogs_usd,
        'products',coalesce((
          select jsonb_agg(
            jsonb_build_object(
              'sku',r.product_code,
              'productCode',r.product_code,
              'productName',r.product_name,
              'unit',r.unit,
              'purchasedSoldQtyGross',r.purchased_sold_qty_gross,
              'zeroCostSoldQtyGross',r.zero_cost_sold_qty_gross,
              'totalSoldQtyGross',r.total_sold_qty_gross,
              'purchasedReturnQty',r.purchased_return_qty,
              'zeroCostReturnQty',r.zero_cost_return_qty,
              'totalReturnQty',r.total_return_qty,
              'purchasedSoldQty',r.purchased_sold_qty,
              'zeroCostSoldQty',r.zero_cost_sold_qty,
              'totalSoldQty',r.total_sold_qty,
              'purchasedUnitCost',r.purchased_unit_cost,
              'totalCOGSUSD',r.cogs_usd,
              'transactionCount',r.transaction_count,
              'costStatus',case
                when r.missing_cost_row_count > 0 then 'MISSING_COST'
                when r.unknown_source_row_count > 0 then 'UNKNOWN_SOURCE'
                when r.zero_cost_nonzero_value_row_count > 0 then 'ZERO_COST_VALUE_ERROR'
                else 'OK'
              end,
              'missingCostRowCount',r.missing_cost_row_count,
              'missingCostQty',r.missing_cost_qty
            )
            order by r.product_name,r.product_code
          )
          from rows r
          where r.location_code=l.location_code
        ),'[]'::jsonb)
      )
      order by l.location_name,l.location_code
    ),'[]'::jsonb
  ) into v_locations
  from locations l;

  select jsonb_build_object(
    'purchasedSoldQtyGross',round(coalesce(sum(r.purchased_sold_qty_gross),0),6),
    'zeroCostSoldQtyGross',round(coalesce(sum(r.zero_cost_sold_qty_gross),0),6),
    'totalSoldQtyGross',round(coalesce(sum(r.total_sold_qty_gross),0),6),
    'purchasedReturnQty',round(coalesce(sum(r.purchased_return_qty),0),6),
    'zeroCostReturnQty',round(coalesce(sum(r.zero_cost_return_qty),0),6),
    'totalReturnQty',round(coalesce(sum(r.total_return_qty),0),6),
    'purchasedSoldQty',round(coalesce(sum(r.purchased_sold_qty),0),6),
    'zeroCostSoldQty',round(coalesce(sum(r.zero_cost_sold_qty),0),6),
    'totalSoldQty',round(coalesce(sum(r.total_sold_qty),0),6),
    'dailyCOGSUSD',round(coalesce(sum(r.cogs_usd),0),2)
  ) into v_totals
  from public.bb_cogs_period_rows_internal(p_date,p_date + 1) r;

  select jsonb_build_object(
    'hasIssues',(
      coalesce(sum(r.missing_cost_row_count),0)
      + coalesce(sum(r.unknown_source_row_count),0)
      + coalesce(sum(r.zero_cost_nonzero_value_row_count),0)
    ) > 0,
    'missingCostRowCount',coalesce(sum(r.missing_cost_row_count),0)::integer,
    'missingCostQty',round(coalesce(sum(r.missing_cost_qty),0),6),
    'unknownSourceRowCount',coalesce(sum(r.unknown_source_row_count),0)::integer,
    'unknownSourceQty',round(coalesce(sum(r.unknown_source_qty),0),6),
    'zeroCostNonzeroValueRowCount',coalesce(sum(r.zero_cost_nonzero_value_row_count),0)::integer,
    'zeroCostNonzeroValueUSD',round(coalesce(sum(r.zero_cost_nonzero_value_usd),0),2)
  ) into v_data_quality
  from public.bb_cogs_period_rows_internal(p_date,p_date + 1) r;

  select count(distinct r.location_code)::integer,count(*)::integer
  into v_location_count,v_product_count
  from public.bb_cogs_period_rows_internal(p_date,p_date + 1) r;

  return jsonb_build_object(
    'success',true,
    'version','DAILY-COGS-REPORT-V1',
    'reportDate',p_date::text,
    'currency','USD',
    'generatedAt',to_char(current_timestamp at time zone 'Asia/Phnom_Penh','YYYY-MM-DD HH24:MI:SS'),
    'valuationRule','PURCHASED_SOLD_QTY_X_COST_SNAPSHOT',
    'zeroCostRule','ZERO_COST_SOLD_QTY_X_0',
    'groupingRule','DATE_LOCATION_SKU',
    'locationCount',v_location_count,
    'productRowCount',v_product_count,
    'totals',v_totals,
    'locations',v_locations,
    'dataQuality',v_data_quality
  );
end;
$function$
