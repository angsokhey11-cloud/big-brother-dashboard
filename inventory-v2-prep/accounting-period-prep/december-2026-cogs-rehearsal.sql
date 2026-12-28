-- Isolated empty rehearsal only. Do not execute on production.
begin;
do $$begin
 if exists(select from auth.users) or exists(select from public.products) or exists(select from public.stock_activity) then raise exception 'Empty rehearsal required';end if;
end $$;
insert into public.products(product_code,product_name) values('CHM-220','Melon fixture'),('COST-OTHER','Unapproved fixture');
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,movement_type,flow,from_bucket,to_bucket,unit_cost,line_value) values
 ('CST-001','2026-10-01','CHM-220',100,'PURCHASE','INFLOW','EXTERNAL','WAREHOUSE_GOOD',.45,45),
 ('CST-002','2026-10-05','CHM-220',96,'STOCK_ADJUSTMENT','OUTFLOW','WAREHOUSE_GOOD','ADJUSTMENT_SWAP',.45,-43.2),
 ('CST-003','2026-10-01','COST-OTHER',100,'PURCHASE','INFLOW','EXTERNAL','WAREHOUSE_GOOD',2,200),
 ('CST-004','2026-10-06','COST-OTHER',20,'STOCK_ADJUSTMENT','OUTFLOW','WAREHOUSE_GOOD','EXTERNAL',2,-40),
 ('CST-005','2026-11-02','COST-OTHER',5,'DIRECT_SALE','OUTFLOW','WAREHOUSE_GOOD','EXTERNAL',2,10),
 ('CST-006','2026-11-03','COST-OTHER',3,'STOCK_ADJUSTMENT','INFLOW','ADJUSTMENT_SWAP','WAREHOUSE_GOOD',2,6),
 ('CST-007','2026-12-02','COST-OTHER',10,'PURCHASE','INFLOW','EXTERNAL','WAREHOUSE_GOOD',2,20),
 ('CST-008','2026-12-04','CHM-220',2,'DIRECT_SALE','OUTFLOW','WAREHOUSE_GOOD','EXTERNAL',.44,.88),
 ('CST-009','2026-12-05','CHM-220',1,'DIRECT_SALE_RETURN','INFLOW','EXTERNAL','WAREHOUSE_GOOD',.44,.44),
 ('CST-010','2026-12-05','COST-OTHER',5,'DIRECT_SALE','OUTFLOW','WAREHOUSE_GOOD','EXTERNAL',2,10),
 ('CST-011','2026-12-05','CHM-220',3,'DIRECT_SALE','OUTFLOW','WAREHOUSE_ZERO_COST','EXTERNAL',0,0);
create temp table old_basis as select * from public.bb_cogs_monthly_cost_basis_internal('2026-11-01','2026-12-01');
create temp table old_activity as select md5(string_agg(to_jsonb(a)::text,',' order by transaction_id)) hash from public.stock_activity a;
insert into public.app_user_allowlist(email,role) values('cost-test-admin@example.invalid','admin');
insert into auth.users(id,email) values('00000000-0000-4000-8000-000000000077','cost-test-admin@example.invalid');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000077',true);
insert into public.app_user_module_access(user_id,module_key,can_view) values('00000000-0000-4000-8000-000000000077','expenses',true) on conflict(user_id,module_key) do update set can_view=true;

-- BIG BROTHER: December 2026 cost correction approved 28-Dec-2026.
-- Report-only: no mutation of stock_activity, purchase, invoice, or V2 tables.
-- Reject drift: these exact existing function bodies were reviewed in production.
do $guard$ begin
 if md5(pg_get_functiondef('public.bb_cogs_monthly_cost_basis_internal(date,date)'::regprocedure)) <> '38b540ee0a017956199b9adc6ad7f955'
 or md5(pg_get_functiondef('public.bb_cogs_monthly_report(integer,integer)'::regprocedure)) <> 'f66f12a4d040086ec6744031e73df172'
 then raise exception 'Legacy COGS function drift; review required'; end if;
 if (select enabled from bb_inventory_v2.control where singleton) is distinct from false then
 raise exception 'V2 must remain disabled for this reporting patch'; end if;
end $guard$;
CREATE OR REPLACE FUNCTION public.bb_cogs_monthly_cost_basis_internal(p_start_date date, p_end_date_exclusive date)
 RETURNS TABLE(product_code text, opening_purchased_qty numeric, opening_purchased_value_usd numeric, purchase_received_qty numeric, purchase_inventory_value_usd numeric, monthly_available_purchased_qty numeric, monthly_available_purchased_value_usd numeric, monthly_average_purchased_cost numeric, cost_basis_status text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- Effective December 2026: normalize signed STOCK_ADJUSTMENT outflows
-- in opening value; historic reports before December remain unchanged.
-- Admin approved exactly these December 2026 average costs on 28-Dec-2026.
-- They override the report unit cost, not inventory value or transactions.
with approved_rates as (
  select v.sku,v.rate
  from (values
    ('CH-O220'::text,0.45::numeric),
    ('CHM-220'::text,0.45::numeric),
    ('CHM-M220'::text,0.45::numeric),
    ('CHP-220'::text,0.45::numeric),
    ('CHS-220'::text,0.45::numeric),
    ('CHT-220'::text,0.45::numeric),
    ('KIR0-830'::text,1.96::numeric),
    ('KIR3-830'::text,1.96::numeric),
    ('KIR3-2L'::text,3.70::numeric),
    ('KIRB-2L'::text,3.70::numeric),
    ('KIRP-Y135'::text,0.56::numeric),
    ('KIRS-Y135'::text,0.56::numeric),
    ('KIRV-Y135'::text,0.56::numeric)
  ) v(sku,rate)
  where p_start_date=date '2026-12-01' and p_end_date_exclusive=date '2027-01-01'
),
opening_movements as (
  select a.product_code,coalesce(a.qty,0) qty,
    coalesce(a.line_value,coalesce(a.qty,0)*coalesce(a.unit_cost,0),0) val,
    case
      when upper(coalesce(a.to_bucket,'')) in ('WAREHOUSE_GOOD','BATCH_PENDING')
        and upper(coalesce(a.from_bucket,'')) not in ('WAREHOUSE_GOOD','BATCH_PENDING') then 1
      when upper(coalesce(a.from_bucket,'')) in ('WAREHOUSE_GOOD','BATCH_PENDING')
        and upper(coalesce(a.to_bucket,'')) not in ('WAREHOUSE_GOOD','BATCH_PENDING') then -1
      else 0 end direction,
    upper(coalesce(a.movement_type,'')) movement_type
  from public.stock_activity a
  where a.activity_date<p_start_date and nullif(trim(coalesce(a.product_code,'')),'') is not null
),
opening_balance as (
  select m.product_code,sum(m.qty*m.direction)::numeric opening_qty,
    sum(m.direction*case
      when p_start_date>=date '2026-12-01' and m.direction=-1
        and m.movement_type='STOCK_ADJUSTMENT' and m.val<0 then -m.val
      else m.val end)::numeric opening_value
  from opening_movements m group by m.product_code
),
purchase_receipts as (
  select a.product_code,sum(coalesce(a.qty,0))::numeric received_qty,
    sum(coalesce(a.line_value,coalesce(a.qty,0)*coalesce(a.unit_cost,0),0))::numeric received_value
  from public.stock_activity a
  where a.activity_date>=p_start_date and a.activity_date<p_end_date_exclusive
    and upper(coalesce(a.movement_type,''))='PURCHASE'
    and upper(coalesce(a.from_bucket,''))='EXTERNAL'
    and upper(coalesce(a.to_bucket,''))='WAREHOUSE_GOOD'
    and nullif(trim(coalesce(a.product_code,'')),'') is not null
  group by a.product_code
),
product_keys as (
  select o.product_code from opening_balance o
  union select r.product_code from purchase_receipts r
  union select v.sku from approved_rates v
),
basis as (
  select k.product_code, coalesce(o.opening_qty,0)::numeric opening_qty,
    coalesce(o.opening_value,0)::numeric opening_value,
    coalesce(r.received_qty,0)::numeric received_qty,
    coalesce(r.received_value,0)::numeric received_value, v.rate approved_rate
  from product_keys k left join opening_balance o using(product_code)
  left join purchase_receipts r using(product_code)
  left join approved_rates v on v.sku=k.product_code
)
select b.product_code,
  round(b.opening_qty,6),round(b.opening_value,6),
  round(b.received_qty,6),round(b.received_value,6),
  round(b.opening_qty+b.received_qty,6),round(b.opening_value+b.received_value,6),
  case when b.approved_rate is not null then b.approved_rate
    when b.opening_qty+b.received_qty>0.000001 then
      round((b.opening_value+b.received_value)/(b.opening_qty+b.received_qty),6)
    else 0::numeric end,
  case when b.approved_rate is not null then 'APPROVED_DECEMBER_OVERRIDE'
    when b.opening_qty+b.received_qty<=0.000001 then 'NO_PURCHASED_QTY_BASIS'
    when b.opening_value+b.received_value<=0.000001 then 'NO_PURCHASED_VALUE_BASIS'
    else 'OK' end::text
from basis b;
$function$;

CREATE OR REPLACE FUNCTION public.bb_cogs_monthly_report(p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$


declare


  v_start_date date;

  v_end_date date;

  v_period_label text;

  v_locations jsonb;

  v_daily_totals jsonb;

  v_totals jsonb;

  v_data_quality jsonb;


begin



  /* ==========================================================
     ACCESS
     ========================================================== */

  if not public.bb_is_active_user() then

    raise exception
      'BIG BROTHER access denied';

  end if;



  if not (public.bb_has_module_access('route.cogs-monthly','view') or public.bb_has_module_access('expenses','view')) then

    raise exception
      'Expenses / COGS view access denied';

  end if;



  /* ==========================================================
     VALIDATION
     ========================================================== */

  if

    p_year is null

    or

    p_year < 2000

    or

    p_year > 2200

  then

    raise exception
      'Valid Report Year is required';

  end if;



  if

    p_month is null

    or

    p_month < 1

    or

    p_month > 12

  then

    raise exception
      'Report Month must be between 1 and 12';

  end if;



  /* ==========================================================
     PERIOD
     ========================================================== */

  v_start_date :=

    make_date(
      p_year,
      p_month,
      1
    );


  v_end_date :=

    (
      v_start_date
      +
      interval '1 month'
    )::date;


  if bb_inventory_v2.is_v2_period(v_start_date,v_end_date) then
    return bb_inventory_v2.cogs_report_json(v_start_date,v_end_date,'month');
  end if;
  v_period_label :=

    to_char(
      v_start_date,
      'FMMonth YYYY'
    );



  /* ==========================================================
     MONTH → LOCATION → SKU
     ========================================================== */

  with rows as (

    select *

    from public.bb_cogs_monthly_rows_v2_internal(
      v_start_date,
      v_end_date
    )

  ),


  locations as (

    select

      r.location_code,


      max(
        r.location_name
      )
      as location_name,


      sum(
        r.purchased_sold_qty
      )::numeric
      as purchased_sold_qty,


      sum(
        r.zero_cost_sold_qty
      )::numeric
      as zero_cost_sold_qty,


      sum(
        r.total_sold_qty
      )::numeric
      as total_sold_qty,


      sum(
        r.cogs_usd
      )::numeric
      as cogs_usd


    from rows r


    group by
      r.location_code

  )


  select

    coalesce(

      jsonb_agg(

        jsonb_build_object(


          'locationCode',
            l.location_code,


          'locationName',
            l.location_name,


          'purchasedSoldQty',

            round(
              l.purchased_sold_qty,
              6
            ),


          'zeroCostSoldQty',

            round(
              l.zero_cost_sold_qty,
              6
            ),


          'totalSoldQty',

            round(
              l.total_sold_qty,
              6
            ),


          'locationCOGSUSD',

            round(
              l.cogs_usd,
              2
            ),



          'products',

            coalesce(

              (

                select

                  jsonb_agg(

                    jsonb_build_object(


                      'sku',
                        r.product_code,


                      'productCode',
                        r.product_code,


                      'productName',
                        r.product_name,


                      'unit',
                        r.unit,



                      /* ======================================
                         SALES / RETURN QTY
                         ====================================== */

                      'purchasedSoldQtyGross',
                        round(
                          r.purchased_sold_qty_gross,
                          6
                        ),


                      'zeroCostSoldQtyGross',
                        round(
                          r.zero_cost_sold_qty_gross,
                          6
                        ),


                      'totalSoldQtyGross',
                        round(
                          r.total_sold_qty_gross,
                          6
                        ),


                      'purchasedReturnQty',
                        round(
                          r.purchased_return_qty,
                          6
                        ),


                      'zeroCostReturnQty',
                        round(
                          r.zero_cost_return_qty,
                          6
                        ),


                      'totalReturnQty',
                        round(
                          r.total_return_qty,
                          6
                        ),


                      'purchasedSoldQty',
                        round(
                          r.purchased_sold_qty,
                          6
                        ),


                      'zeroCostSoldQty',
                        round(
                          r.zero_cost_sold_qty,
                          6
                        ),


                      'totalSoldQty',
                        round(
                          r.total_sold_qty,
                          6
                        ),



                      /* ======================================
                         MONTHLY WEIGHTED AVERAGE COST BASIS
                         ====================================== */

                      'openingPurchasedQty',
                        round(
                          r.opening_purchased_qty,
                          6
                        ),


                      'openingPurchasedValueUSD',
                        round(
                          r.opening_purchased_value_usd,
                          2
                        ),


                      'purchaseReceivedQty',
                        round(
                          r.purchase_received_qty,
                          6
                        ),


                      'purchaseInventoryValueUSD',
                        round(
                          r.purchase_inventory_value_usd,
                          2
                        ),


                      'monthlyAvailablePurchasedQty',
                        round(
                          r.monthly_available_purchased_qty,
                          6
                        ),


                      'monthlyAvailablePurchasedValueUSD',
                        round(
                          r.monthly_available_purchased_value_usd,
                          2
                        ),


                      'monthlyAveragePurchasedCost',
                        round(
                          r.monthly_average_purchased_cost,
                          6
                        ),



                      /* Backward-compatible frontend field */

                      'purchasedUnitCost',
                        round(
                          r.monthly_average_purchased_cost,
                          6
                        ),



                      /* ======================================
                         COGS
                         ====================================== */

                      'totalCOGSUSD',
                        round(
                          r.cogs_usd,
                          2
                        ),



                      'transactionCount',
                        r.transaction_count,



                      /* ======================================
                         COST STATUS
                         ====================================== */

                      'costStatus',

                        case


                          when

                            r.monthly_missing_cost_flag
                            >
                            0

                          then

                            'MISSING_MONTHLY_COST_BASIS'


                          when

                            r.unknown_source_row_count
                            >
                            0

                          then

                            'UNKNOWN_SOURCE'


                          when

                            r.zero_cost_nonzero_value_row_count
                            >
                            0

                          then

                            'ZERO_COST_VALUE_ERROR'


                          else

                            'OK'


                        end,



                      'missingCostRowCount',
                        r.monthly_missing_cost_flag,


                      'missingCostQty',
                        round(
                          r.monthly_missing_cost_qty,
                          6
                        ),



                      /* Historical sale snapshot warning
                         retained for audit only. */

                      'historicalSnapshotMissingCostRowCount',
                        r.historical_snapshot_missing_cost_row_count,


                      'historicalSnapshotMissingCostQty',
                        round(
                          r.historical_snapshot_missing_cost_qty,
                          6
                        )


                    )

                    order by

                      r.product_name,
                      r.product_code

                  )


                from rows r


                where

                  r.location_code =
                  l.location_code

              ),

              '[]'::jsonb

            )


        )

        order by

          l.location_name,
          l.location_code

      ),

      '[]'::jsonb

    )


  into
    v_locations


  from locations l;



  /* ==========================================================
     DAILY BREAKDOWN INSIDE THE MONTHLY REPORT

     IMPORTANT:
     This is NOT the standalone Daily COGS method.

     Inside Monthly Report:
     each day's Net Purchased Sold Qty is valued with the
     SAME Monthly Weighted Average Cost.

     Therefore Daily Breakdown always reconciles exactly to
     official Monthly COGS.
     ========================================================== */

  with


  period_rows as (

    select *

    from public.bb_cogs_period_rows_internal(
      v_start_date,
      v_end_date
    )

  ),


  basis as (

    select *

    from public.bb_cogs_monthly_cost_basis_internal(
      v_start_date,
      v_end_date
    )

  ),


  daily_product as (

    select

      r.report_date,

      r.product_code,


      sum(
        r.purchased_sold_qty
      )::numeric
      as purchased_sold_qty,


      sum(
        r.zero_cost_sold_qty
      )::numeric
      as zero_cost_sold_qty,


      sum(
        r.total_sold_qty
      )::numeric
      as total_sold_qty,


      max(
        coalesce(
          b.monthly_average_purchased_cost,
          0
        )
      )::numeric
      as monthly_average_cost


    from period_rows r


    left join basis b

      on b.product_code =
         r.product_code


    group by

      r.report_date,
      r.product_code

  ),


  days as (

    select

      d.report_date,


      sum(
        d.purchased_sold_qty
      )::numeric
      as purchased_sold_qty,


      sum(
        d.zero_cost_sold_qty
      )::numeric
      as zero_cost_sold_qty,


      sum(
        d.total_sold_qty
      )::numeric
      as total_sold_qty,


      sum(

        d.purchased_sold_qty
        *
        d.monthly_average_cost

      )::numeric
      as cogs_usd


    from daily_product d


    group by
      d.report_date

  )


  select

    coalesce(

      jsonb_agg(

        jsonb_build_object(


          'date',
            d.report_date::text,


          'purchasedSoldQty',
            round(
              d.purchased_sold_qty,
              6
            ),


          'zeroCostSoldQty',
            round(
              d.zero_cost_sold_qty,
              6
            ),


          'totalSoldQty',
            round(
              d.total_sold_qty,
              6
            ),


          'dailyCOGSUSD',
            round(
              d.cogs_usd,
              2
            )


        )

        order by
          d.report_date

      ),

      '[]'::jsonb

    )


  into
    v_daily_totals


  from days d;



  /* ==========================================================
     MONTH TOTAL
     ========================================================== */

  select

    jsonb_build_object(


      'purchasedSoldQtyGross',

        round(

          coalesce(
            sum(
              r.purchased_sold_qty_gross
            ),
            0
          ),

          6

        ),


      'zeroCostSoldQtyGross',

        round(

          coalesce(
            sum(
              r.zero_cost_sold_qty_gross
            ),
            0
          ),

          6

        ),


      'totalSoldQtyGross',

        round(

          coalesce(
            sum(
              r.total_sold_qty_gross
            ),
            0
          ),

          6

        ),



      'purchasedReturnQty',

        round(

          coalesce(
            sum(
              r.purchased_return_qty
            ),
            0
          ),

          6

        ),


      'zeroCostReturnQty',

        round(

          coalesce(
            sum(
              r.zero_cost_return_qty
            ),
            0
          ),

          6

        ),


      'totalReturnQty',

        round(

          coalesce(
            sum(
              r.total_return_qty
            ),
            0
          ),

          6

        ),



      'purchasedSoldQty',

        round(

          coalesce(
            sum(
              r.purchased_sold_qty
            ),
            0
          ),

          6

        ),


      'zeroCostSoldQty',

        round(

          coalesce(
            sum(
              r.zero_cost_sold_qty
            ),
            0
          ),

          6

        ),


      'totalSoldQty',

        round(

          coalesce(
            sum(
              r.total_sold_qty
            ),
            0
          ),

          6

        ),



      'totalMonthlyCOGSUSD',

        round(

          coalesce(
            sum(
              r.cogs_usd
            ),
            0
          ),

          2

        )


    )


  into
    v_totals


  from public.bb_cogs_monthly_rows_v2_internal(
    v_start_date,
    v_end_date
  ) r;



  /* ==========================================================
     DATA QUALITY V2
     ========================================================== */

  select

    jsonb_build_object(


      'hasIssues',

        (

          coalesce(
            sum(
              r.monthly_missing_cost_flag
            ),
            0
          )

          +

          coalesce(
            sum(
              r.unknown_source_row_count
            ),
            0
          )

          +

          coalesce(
            sum(
              r.zero_cost_nonzero_value_row_count
            ),
            0
          )

        )
        >
        0,



      /* Monthly costing issues */

      'missingCostRowCount',

        coalesce(
          sum(
            r.monthly_missing_cost_flag
          ),
          0
        )::integer,


      'missingCostQty',

        round(

          coalesce(
            sum(
              r.monthly_missing_cost_qty
            ),
            0
          ),

          6

        ),



      /* Old sale cost snapshots retained only for audit */

      'hasHistoricalSnapshotIssues',

        coalesce(
          sum(
            r.historical_snapshot_missing_cost_row_count
          ),
          0
        )
        >
        0,


      'historicalSnapshotMissingCostRowCount',

        coalesce(
          sum(
            r.historical_snapshot_missing_cost_row_count
          ),
          0
        )::integer,


      'historicalSnapshotMissingCostQty',

        round(

          coalesce(
            sum(
              r.historical_snapshot_missing_cost_qty
            ),
            0
          ),

          6

        ),



      'unknownSourceRowCount',

        coalesce(
          sum(
            r.unknown_source_row_count
          ),
          0
        )::integer,


      'unknownSourceQty',

        round(

          coalesce(
            sum(
              r.unknown_source_qty
            ),
            0
          ),

          6

        ),



      'zeroCostNonzeroValueRowCount',

        coalesce(
          sum(
            r.zero_cost_nonzero_value_row_count
          ),
          0
        )::integer,


      'zeroCostNonzeroValueUSD',

        round(

          coalesce(
            sum(
              r.zero_cost_nonzero_value_usd
            ),
            0
          ),

          2

        )


    )


  into
    v_data_quality


  from public.bb_cogs_monthly_rows_v2_internal(
    v_start_date,
    v_end_date
  ) r;



  /* ==========================================================
     RESPONSE
     ========================================================== */

  return

    jsonb_build_object(


      'success',
        true,


      'version',
        'MONTHLY-COGS-REPORT-V2',


      'year',
        p_year,


      'month',
        p_month,


      'periodStart',
        v_start_date::text,


      'periodEndExclusive',
        v_end_date::text,


      'periodLabel',
        v_period_label,


      'currency',
        'USD',



      'generatedAt',

        to_char(

          current_timestamp
          at time zone
          'Asia/Phnom_Penh',

          'YYYY-MM-DD HH24:MI:SS'

        ),



      'valuationRule',

        'NET_PURCHASED_SOLD_QTY_X_MONTHLY_PERIODIC_WEIGHTED_AVERAGE_COST',



      'approvedMonthlyCostRates', coalesce((select jsonb_object_agg(x.product_code,x.monthly_average_purchased_cost) from public.bb_cogs_monthly_cost_basis_internal(v_start_date,v_end_date) x where x.cost_basis_status='APPROVED_DECEMBER_OVERRIDE'),'{}'::jsonb),
      'costBasisRule',

        case when v_start_date=date '2026-12-01' then 'APPROVED_DECEMBER_RATES_FOR_LISTED_SKUS_OTHERWISE_PERIODIC_WEIGHTED_AVERAGE' else 'OPENING_PURCHASED_VALUE_PLUS_RECEIVED_PURCHASE_VALUE_DIV_OPENING_PURCHASED_QTY_PLUS_RECEIVED_PURCHASE_QTY' end,



      'purchaseRecognitionRule',

        'ACTUAL_PURCHASE_STOCK_RECEIPTS_INCLUDING_PROMOTION_QTY',



      'reversalRule',

        'PURCHASED_INVOICE_REVERSAL_REDUCES_NET_PURCHASED_SOLD_QTY',



      'zeroCostRule',

        'ZERO_COST_STOCK_EXCLUDED_FROM_PURCHASED_COST_BASIS_AND_COGS',



      'groupingRule',

        'MONTH_LOCATION_SKU',



      'totals',
        v_totals,


      'dailyTotals',
        v_daily_totals,


      'locations',
        v_locations,


      'dataQuality',
        v_data_quality


    );


end;


$function$;
-- Retain existing grants; explicitly prevent access to the internal basis.
revoke execute on function public.bb_cogs_monthly_cost_basis_internal(date,date) from public,anon,authenticated,service_role;
do $verify$ begin
 if (select count(*) from public.bb_cogs_monthly_cost_basis_internal('2026-12-01','2027-01-01') where cost_basis_status='APPROVED_DECEMBER_OVERRIDE')<>13 then raise exception 'Approved cost rate coverage failed'; end if;
 if exists(select from public.bb_cogs_monthly_cost_basis_internal('2026-11-01','2026-12-01') where cost_basis_status='APPROVED_DECEMBER_OVERRIDE') or exists(select from public.bb_cogs_monthly_cost_basis_internal('2027-01-01','2027-02-01') where cost_basis_status='APPROVED_DECEMBER_OVERRIDE') then raise exception 'Approved rate scope invalid'; end if;
end $verify$;
do $test$
declare r record; j jsonb; day jsonb;
begin
 if exists((select * from old_basis except select * from public.bb_cogs_monthly_cost_basis_internal('2026-11-01','2026-12-01')) union all (select * from public.bb_cogs_monthly_cost_basis_internal('2026-11-01','2026-12-01') except select * from old_basis)) then raise exception 'November changed';end if;
 select * into r from public.bb_cogs_monthly_cost_basis_internal('2026-12-01','2027-01-01') where product_code='CHM-220';
 if r.opening_purchased_qty<>4 or r.opening_purchased_value_usd<>1.8 or r.monthly_average_purchased_cost<>.45 or r.cost_basis_status<>'APPROVED_DECEMBER_OVERRIDE' then raise exception 'Melon basis mismatch: %',r;end if;
 select * into r from public.bb_cogs_monthly_cost_basis_internal('2026-12-01','2027-01-01') where product_code='COST-OTHER';
 if r.opening_purchased_qty<>78 or r.opening_purchased_value_usd<>156 or r.monthly_average_purchased_cost<>2 or r.cost_basis_status<>'OK' then raise exception 'Unapproved correction mismatch: %',r;end if;
 if exists(select from public.bb_cogs_monthly_cost_basis_internal('2027-01-01','2027-02-01') where cost_basis_status='APPROVED_DECEMBER_OVERRIDE') then raise exception 'January override leak';end if;
 if (select hash from old_activity) is distinct from (select md5(string_agg(to_jsonb(a)::text,',' order by transaction_id)) from public.stock_activity a) then raise exception 'Ledger changed';end if;
 if has_function_privilege('anon','public.bb_cogs_monthly_cost_basis_internal(date,date)','execute') or has_function_privilege('authenticated','public.bb_cogs_monthly_cost_basis_internal(date,date)','execute') then raise exception 'Internal function exposed';end if;
 if not public.bb_is_admin() or not public.bb_is_active_user() then raise exception 'Fixture admin invalid';end if;
 j:=public.bb_cogs_monthly_report(2026,12);
 if (j#>>'{totals,totalMonthlyCOGSUSD}')::numeric<>10.45 then raise exception 'COGS total mismatch %',j->'totals';end if;
 if (select sum((x->>'dailyCOGSUSD')::numeric) from jsonb_array_elements(j->'dailyTotals') x)<>10.45 then raise exception 'Daily breakdown mismatch';end if;
 if (select count(*) from jsonb_object_keys(j->'approvedMonthlyCostRates'))<>13 or (j#>>'{approvedMonthlyCostRates,CHM-220}')::numeric<>.45 then raise exception 'Report approval metadata missing';end if;
 day:=public.bb_cogs_daily_report('2026-12-04');
 if (day#>>'{totals,dailyCOGSUSD}')::numeric<>.88 then raise exception 'Standalone daily snapshot changed';end if;
end $test$;
select 'PASS: sign fix, exact rates, prior period unchanged, net sales/returns, zero cost, report metadata, day reconciliation, standalone snapshots, private grants, ledger unchanged' result;

rollback;
