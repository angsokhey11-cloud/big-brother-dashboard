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



      'costBasisRule',

        'OPENING_PURCHASED_VALUE_PLUS_RECEIVED_PURCHASE_VALUE_DIV_OPENING_PURCHASED_QTY_PLUS_RECEIVED_PURCHASE_QTY',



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


$function$
