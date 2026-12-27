CREATE OR REPLACE FUNCTION public.bb_stock_report_fast()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$

declare

  v_products jsonb;

  v_groups jsonb;

  v_exact jsonb;

  v_totals jsonb;

  v_grouped jsonb;

  v_last text;

  v_revision text;

begin


  if not public.bb_is_active_user()

     or

     not (

       public.bb_has_module_access(
         'Stock Report',
         'view'
       )

       or

       public.bb_has_module_access(
         'Stock Management',
         'view'
       )

     )

  then

    raise exception
      'Stock Report access denied';

  end if;



  if not public.bb_stock_ready_internal() then

    raise exception
      'Stock Supabase cutover is not ready yet';

  end if;



  v_revision :=

    (
      select s.revision::text

      from public.stock_cutover_state s

      where s.state_id
            =
            'MAIN'
    );



  -- ==========================================================
  -- EXACT PRODUCT DATA
  -- ==========================================================

  select coalesce(

    jsonb_agg(

      jsonb_build_object(

        'productCode',
          r.product_code,

        'productName',
          r.product_name,

        'category',
          r.category,

        'unit',
          r.unit,

        'barcode',
          r.barcode,


        'warehouseGood',
          r.warehouse_good,

        'warehousePurchased',
          r.warehouse_good,

        'warehouseZeroCost',
          r.warehouse_zero_cost,

        'warehousePhysical',
          r.warehouse_good
          +
          r.warehouse_zero_cost,


        'batchPending',
          r.batch_pending,

        'batchPurchased',
          r.batch_pending,

        'batchZeroCost',
          r.batch_zero_cost,

        'batchPhysical',
          r.batch_pending
          +
          r.batch_zero_cost,


        'damaged',
          r.damaged,


        'totalPurchasedGood',
          r.total_purchased_good,

        'totalZeroCostGood',
          r.total_zero_cost_good,

        'totalGood',
          r.total_good,


        'averageCost',
          r.average_cost,


        'warehouseValue',
          r.warehouse_value,

        'batchValue',
          r.batch_value,

        'totalValue',
          r.total_value,


        'batches',
          r.batches

      )

      order by (select p.sort_order from public.products p where p.product_code=r.product_code),r.product_name,r.product_code

    ),

    '[]'::jsonb

  )

  into v_products

  from public.bb_stock_product_rows_zero_cost_v1_internal() r;



  -- ==========================================================
  -- GROUPED PRODUCTS
  -- ==========================================================

  with rows as (

    select *

    from public.bb_stock_product_rows_zero_cost_v1_internal()

  ),

  gm as (

    select

      g.group_code,
      g.group_name,

      r.*

    from public.product_group_mapping m

    join public.product_groups g
      on g.group_code
         =
         m.group_code

     and g.active
         =
         true

    join rows r
      on r.product_code
         =
         m.product_code

    where m.use_group
          =
          true

      and lower(
        coalesce(
          m.status,
          'active'
        )
      ) = 'active'

  )


  select coalesce(

    jsonb_agg(

      jsonb_build_object(

        'entryType',
          'GROUP',

        'groupCode',
          x.group_code,

        'groupName',
          x.group_name,

        'unit',
          x.group_unit,

        'memberCount',
          x.member_count,


        'warehouseGood',
          x.wh_purchased,

        'warehousePurchased',
          x.wh_purchased,

        'warehouseZeroCost',
          x.wh_zero,

        'warehousePhysical',
          x.wh_purchased
          +
          x.wh_zero,


        'batchPending',
          x.batch_purchased,

        'batchPurchased',
          x.batch_purchased,

        'batchZeroCost',
          x.batch_zero,

        'batchPhysical',
          x.batch_purchased
          +
          x.batch_zero,


        'totalPurchasedGood',
          x.total_purchased,

        'totalZeroCostGood',
          x.total_zero,

        'totalGood',
          x.total_good,

        'damaged',
          x.damaged,


        'averageCost',

          case

            when x.total_purchased > 0

            then round(
              x.total_value
              /
              x.total_purchased,
              6
            )

            else 0

          end,


        'warehouseValue',
          round(
            x.warehouse_value,
            2
          ),

        'batchValue',
          round(
            x.batch_value,
            2
          ),

        'totalValue',
          round(
            x.total_value,
            2
          ),


        'batches',
          coalesce(
            x.batches,
            '[]'::jsonb
          ),


        'members',
          x.members

      )

      order by (select min(p.sort_order) from public.products p join public.product_group_mapping m on m.product_code=p.product_code where m.group_code=x.group_code and m.use_group and lower(coalesce(m.status,'active'))='active' and p.active),x.group_name,x.group_code

    ),

    '[]'::jsonb

  )

  into v_groups


  from (

    select

      gm.group_code,

      gm.group_name,


      case

        when count(
          distinct nullif(
            gm.unit,
            ''
          )
        ) = 1

        then min(
          gm.unit
        )

        when count(
          distinct nullif(
            gm.unit,
            ''
          )
        ) > 1

        then 'Mixed'

        else ''

      end
      as group_unit,


      count(*)::int
      as member_count,


      sum(
        gm.warehouse_good
      )
      as wh_purchased,


      sum(
        gm.warehouse_zero_cost
      )
      as wh_zero,


      sum(
        gm.batch_pending
      )
      as batch_purchased,


      sum(
        gm.batch_zero_cost
      )
      as batch_zero,


      sum(
        gm.total_purchased_good
      )
      as total_purchased,


      sum(
        gm.total_zero_cost_good
      )
      as total_zero,


      sum(
        gm.total_good
      )
      as total_good,


      sum(
        gm.damaged
      )
      as damaged,


      sum(
        gm.warehouse_value
      )
      as warehouse_value,


      sum(
        gm.batch_value
      )
      as batch_value,


      sum(
        gm.total_value
      )
      as total_value,


      jsonb_agg(

        jsonb_build_object(

          'productCode',
            gm.product_code,

          'productName',
            gm.product_name,

          'category',
            gm.category,

          'unit',
            gm.unit,

          'barcode',
            gm.barcode,


          'warehouseGood',
            gm.warehouse_good,

          'warehousePurchased',
            gm.warehouse_good,

          'warehouseZeroCost',
            gm.warehouse_zero_cost,

          'warehousePhysical',
            gm.warehouse_good
            +
            gm.warehouse_zero_cost,


          'batchPending',
            gm.batch_pending,

          'batchPurchased',
            gm.batch_pending,

          'batchZeroCost',
            gm.batch_zero_cost,

          'batchPhysical',
            gm.batch_pending
            +
            gm.batch_zero_cost,


          'totalPurchasedGood',
            gm.total_purchased_good,

          'totalZeroCostGood',
            gm.total_zero_cost_good,

          'totalGood',
            gm.total_good,

          'damaged',
            gm.damaged,


          'averageCost',
            gm.average_cost,

          'warehouseValue',
            gm.warehouse_value,

          'batchValue',
            gm.batch_value,

          'totalValue',
            gm.total_value,

          'batches',
            gm.batches

        )

        order by (select p.sort_order from public.products p where p.product_code=gm.product_code),gm.product_name,gm.product_code

      )
      as members,


      '[]'::jsonb
      as batches


    from gm

    group by
      gm.group_code,
      gm.group_name

  ) x;



  -- ==========================================================
  -- EXACT ITEMS NOT USING GROUP MODE
  -- ==========================================================

  with rows as (

    select *

    from public.bb_stock_product_rows_zero_cost_v1_internal()

  )

  select coalesce(

    jsonb_agg(

      jsonb_build_object(

        'entryType',
          'EXACT',

        'productCode',
          r.product_code,

        'productName',
          r.product_name,

        'category',
          r.category,

        'unit',
          r.unit,

        'barcode',
          r.barcode,


        'warehouseGood',
          r.warehouse_good,

        'warehousePurchased',
          r.warehouse_good,

        'warehouseZeroCost',
          r.warehouse_zero_cost,

        'warehousePhysical',
          r.warehouse_good
          +
          r.warehouse_zero_cost,


        'batchPending',
          r.batch_pending,

        'batchPurchased',
          r.batch_pending,

        'batchZeroCost',
          r.batch_zero_cost,

        'batchPhysical',
          r.batch_pending
          +
          r.batch_zero_cost,


        'damaged',
          r.damaged,


        'totalPurchasedGood',
          r.total_purchased_good,

        'totalZeroCostGood',
          r.total_zero_cost_good,

        'totalGood',
          r.total_good,


        'averageCost',
          r.average_cost,


        'warehouseValue',
          r.warehouse_value,

        'batchValue',
          r.batch_value,

        'totalValue',
          r.total_value,


        'batches',
          r.batches

      )

      order by (select p.sort_order from public.products p where p.product_code=r.product_code),r.product_name,r.product_code

    ),

    '[]'::jsonb

  )

  into v_exact

  from rows r

  where not exists(

    select 1

    from public.product_group_mapping m

    join public.product_groups g
      on g.group_code
         =
         m.group_code

     and g.active
         =
         true

    where m.product_code
          =
          r.product_code

      and m.use_group
          =
          true

      and lower(
        coalesce(
          m.status,
          'active'
        )
      ) = 'active'

  );



  -- ==========================================================
  -- TOTALS
  -- ==========================================================

  select jsonb_build_object(


    -- PURCHASED WAREHOUSE
    'warehouseQty',
      round(
        coalesce(
          sum(
            warehouse_good
          ),
          0
        ),
        6
      ),

    'warehousePurchasedQty',
      round(
        coalesce(
          sum(
            warehouse_good
          ),
          0
        ),
        6
      ),


    -- ZERO-COST WAREHOUSE
    'warehouseZeroCostQty',
      round(
        coalesce(
          sum(
            warehouse_zero_cost
          ),
          0
        ),
        6
      ),


    -- PHYSICAL WAREHOUSE
    'warehousePhysicalQty',
      round(
        coalesce(
          sum(
            warehouse_good
            +
            warehouse_zero_cost
          ),
          0
        ),
        6
      ),


    -- PURCHASED BATCH
    'batchQty',
      round(
        coalesce(
          sum(
            batch_pending
          ),
          0
        ),
        6
      ),

    'batchPurchasedQty',
      round(
        coalesce(
          sum(
            batch_pending
          ),
          0
        ),
        6
      ),


    -- ZERO-COST BATCH
    'batchZeroCostQty',
      round(
        coalesce(
          sum(
            batch_zero_cost
          ),
          0
        ),
        6
      ),


    -- PHYSICAL BATCH
    'batchPhysicalQty',
      round(
        coalesce(
          sum(
            batch_pending
            +
            batch_zero_cost
          ),
          0
        ),
        6
      ),


    'totalPurchasedGoodQty',
      round(
        coalesce(
          sum(
            total_purchased_good
          ),
          0
        ),
        6
      ),


    'totalZeroCostGoodQty',
      round(
        coalesce(
          sum(
            total_zero_cost_good
          ),
          0
        ),
        6
      ),


    'totalGoodQty',
      round(
        coalesce(
          sum(
            total_good
          ),
          0
        ),
        6
      ),


    -- PURCHASED VALUE ONLY
    'warehouseValue',
      round(
        coalesce(
          sum(
            warehouse_value
          ),
          0
        ),
        2
      ),


    'batchValue',
      round(
        coalesce(
          sum(
            batch_value
          ),
          0
        ),
        2
      ),


    'totalGoodValue',
      round(
        coalesce(
          sum(
            total_value
          ),
          0
        ),
        2
      ),


    -- ZERO COST VALUE IS ALWAYS 0
    'zeroCostStockValue',
      0

  )

  into v_totals

  from public.bb_stock_product_rows_zero_cost_v1_internal();



  -- ==========================================================
  -- LAST UPDATE
  -- ==========================================================

  select

    to_char(

      max(x.ts)

      at time zone
      'Asia/Phnom_Penh',

      'YYYY-MM-DD HH24:MI:SS'

    )

  into v_last

  from (

    select max(
      sa.updated_at
    ) as ts

    from public.stock_activity sa


    union all


    select max(
      sb.updated_at
    )

    from public.stock_batches sb


    union all


    select max(
      sbi.updated_at
    )

    from public.stock_batch_items sbi


    union all


    select max(
      sc.imported_at
    )

    from public.stock_cutover_state sc

  ) x;



  v_grouped :=
    jsonb_build_object(

      'mappingValid',
        true,

      'warnings',
        '[]'::jsonb,

      'errors',
        '[]'::jsonb,

      'groups',
        v_groups,

      'exactProducts',
        v_exact

    );



  return jsonb_build_object(

    'success',
      true,

    'version',
      'ZERO-COST-STOCK-DAMAGE-GROUP-V2',

    'revision',
      v_revision,

    'generatedAt',

      to_char(
        now()
        at time zone
        'Asia/Phnom_Penh',
        'YYYY-MM-DD HH24:MI:SS'
      ),

    'lastUpdate',

      coalesce(

        v_last,

        to_char(
          now()
          at time zone
          'Asia/Phnom_Penh',
          'YYYY-MM-DD HH24:MI:SS'
        )

      ),


    'valuationMethod',
      'PURCHASED_PERPETUAL_WEIGHTED_AVERAGE_COST',


    'zeroCostRule',
      'ZERO_COST_EXCLUDED_FROM_PURCHASED_AVERAGE_COST',


    'products',
      v_products,


    'groupedLive',
      v_grouped,


    'totals',
      v_totals,


    'defaultWarehouseLocationCode',
      public.bb_stock_default_warehouse_internal()

  );


end;

$function$
