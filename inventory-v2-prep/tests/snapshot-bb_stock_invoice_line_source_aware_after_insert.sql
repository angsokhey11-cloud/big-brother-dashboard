CREATE OR REPLACE FUNCTION public.bb_stock_invoice_line_source_aware_after_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$


declare


  v_invoice
    public.invoices%rowtype;


  v_allocations jsonb;

  v_elem jsonb;


  v_source text;

  v_alloc_qty numeric;


  v_purchased_sold numeric :=
    0;


  v_zero_sold numeric :=
    0;


  v_alloc_total numeric :=
    0;


  v_available numeric;


  v_movement_id text;

  v_transaction_id text;


  v_location_name text;
  v_warehouse_location_code text := public.bb_stock_default_warehouse_internal();

  v_purchase_cost numeric;


begin
  -- SERVICE / non-stock items are revenue only; never touch inventory.
  if exists (
    select 1
    from public.products p
    where p.product_code=new.product_code
      and (
        upper(coalesce(p.item_type,'PRODUCT'))='SERVICE'
        or coalesce(p.track_stock,true)=false
      )
  ) then
    return new;
  end if;



  /* ==========================================================
     STOCK SYSTEM READY
     ========================================================== */

  if not public.bb_stock_ready_internal() then

    return new;

  end if;



  /* ==========================================================
     INVOICE
     ========================================================== */

  select *

  into
    v_invoice

  from public.invoices

  where invoice_id =
        new.invoice_id;



  if not found then

    return new;

  end if;



  /* ==========================================================
     THIS TRIGGER IS DIRECT SALE ONLY
     ========================================================== */

  if v_invoice.batch_id is not null then return new; end if;



  if

    upper(
      coalesce(
        new.entry_type,
        'EXACT'
      )
    )
    <>
    'EXACT'

    or

    new.product_code is null

  then

    raise exception
      'Direct Sale Stock requires an exact Product Code';

  end if;



  /* ==========================================================
     READ ACCOUNTANT SOURCE ALLOCATION
     ========================================================== */

  v_allocations :=

    coalesce(
      new.stock_allocation_json,
      '[]'::jsonb
    );



  if

    jsonb_typeof(
      v_allocations
    )
    <>
    'array'

    or

    jsonb_array_length(
      v_allocations
    )
    =
    0

  then

    raise exception

      '%: Direct Sale Stock Source is required',

      coalesce(
        new.product_name_snapshot,
        new.product_code
      );

  end if;



  for v_elem in

    select value

    from jsonb_array_elements(
      v_allocations
    )

  loop



    /* --------------------------------------------------------
       Normalize:
       ZERO-COST
       ZERO COST
       ZERO_COST

       all become ZERO_COST
       -------------------------------------------------------- */

    v_source :=

      upper(

        replace(

          replace(

            trim(
              coalesce(
                v_elem->>'source',
                ''
              )
            ),

            '-',
            '_'

          ),

          ' ',
          '_'

        )

      );



    v_alloc_qty :=

      coalesce(

        nullif(
          v_elem->>'qty',
          ''
        )::numeric,

        0

      );



    if v_alloc_qty <= 0 then

      raise exception

        '%: Direct Sale source Qty must be greater than zero',

        coalesce(
          new.product_name_snapshot,
          new.product_code
        );

    end if;



    if v_source = 'PURCHASED' then


      v_purchased_sold :=

        v_purchased_sold
        +
        v_alloc_qty;



    elsif v_source = 'ZERO_COST' then


      v_zero_sold :=

        v_zero_sold
        +
        v_alloc_qty;



    else


      raise exception

        '%: Invalid Direct Sale Stock Source %',

        coalesce(
          new.product_name_snapshot,
          new.product_code
        ),

        coalesce(
          v_source,
          ''
        );


    end if;



    v_alloc_total :=

      v_alloc_total
      +
      v_alloc_qty;


  end loop;



  /* ==========================================================
     ALLOCATION MUST MATCH INVOICE QTY
     ========================================================== */

  if

    abs(
      v_alloc_total
      -
      new.qty
    )
    >
    0.000001

  then

    raise exception

      '%: Direct Sale source allocation % does not match Invoice Qty %',

      coalesce(
        new.product_name_snapshot,
        new.product_code
      ),

      v_alloc_total,

      new.qty;

  end if;



  /* ==========================================================
     STOCK LOCK
     ========================================================== */

  perform pg_advisory_xact_lock(

    hashtext(
      'BB_STOCK_WRITE'
    )

  );



  /* ==========================================================
     CHECK PURCHASED STOCK
     ========================================================== */

  if v_purchased_sold > 0 then


    v_available :=

      public.bb_stock_warehouse_purchased_qty_internal(
        new.product_code
      );



    if

      v_purchased_sold
      >
      v_available
      +
      0.000001

    then

      raise exception

        '%: Purchased Direct Sale Qty % is greater than Purchased Warehouse Stock %',

        coalesce(
          new.product_name_snapshot,
          new.product_code
        ),

        v_purchased_sold,

        v_available;

    end if;


  end if;



  /* ==========================================================
     CHECK ZERO-COST STOCK
     ========================================================== */

  if v_zero_sold > 0 then


    v_available :=

      public.bb_stock_warehouse_zero_cost_qty_internal(
        new.product_code
      );



    if

      v_zero_sold
      >
      v_available
      +
      0.000001

    then

      raise exception

        '%: Zero-Cost Direct Sale Qty % is greater than Zero-Cost Warehouse Stock %',

        coalesce(
          new.product_name_snapshot,
          new.product_code
        ),

        v_zero_sold,

        v_available;

    end if;


  end if;



  /* ==========================================================
     SHARED SALES STOCK MOVEMENT
     ========================================================== */

  select stock_movement_id

  into
    v_movement_id

  from public.sales_stock_sync

  where invoice_id =
        v_invoice.invoice_id

  for update;



  if v_movement_id is null then


    v_movement_id :=

      public.bb_next_prefixed_id(

        'public.stock_activity'::regclass,

        'movement_id',

        'STK',

        6

      );



    insert into public.sales_stock_sync(

      invoice_id,

      invoice_no_snapshot,

      invoice_date,

      batch_number,

      sync_type,

      status,

      stock_movement_id,

      error_text,

      synced_at,

      updated_at

    )

    values(

      v_invoice.invoice_id,

      v_invoice.invoice_no,

      v_invoice.invoice_date,

      null,

      'DIRECT_SALE',

      'Syncing',

      v_movement_id,

      null,

      null,

      now()

    )


    on conflict(
      invoice_id
    )

    do update set


      invoice_no_snapshot =
        excluded.invoice_no_snapshot,


      invoice_date =
        excluded.invoice_date,


      batch_number =
        null,


      sync_type =
        'DIRECT_SALE',


      status =
        'Syncing',


      stock_movement_id =

        coalesce(

          public.sales_stock_sync.stock_movement_id,

          excluded.stock_movement_id

        ),


      error_text =
        null,


      updated_at =
        now()


    returning stock_movement_id

    into
      v_movement_id;


  end if;



  /* ==========================================================
     LOCATION NAME
     ========================================================== */

  select location_name

  into
    v_location_name

  from public.locations

  where location_code =
        v_warehouse_location_code;



  /* ==========================================================
     ZERO-COST DIRECT SALE

     WAREHOUSE_ZERO_COST
     →
     EXTERNAL

     COGS = $0
     ========================================================== */

  if v_zero_sold > 0 then


    v_transaction_id :=

      public.bb_next_prefixed_id(

        'public.stock_activity'::regclass,

        'transaction_id',

        'TRX',

        6

      );



    insert into public.stock_activity(

      transaction_id,

      activity_date,

      activity_type,

      product_code,

      product_name_snapshot,

      qty,

      unit_snapshot,

      location_code,

      from_location_code,

      salesman_staff_id,

      salesman_name_snapshot,

      reference_no,

      related_invoice_no,

      note,

      source_created_at,

      movement_id,

      flow,

      movement_type,

      from_bucket,

      to_bucket,

      source_entity_type,

      source_id,

      source_name,

      customer_id,

      customer_name_snapshot,

      unit_cost,

      line_value,

      location_name_snapshot,

      client_request_id

    )

    values(

      v_transaction_id,

      v_invoice.invoice_date,

      'Stock Out',

      new.product_code,

      coalesce(
        new.product_name_snapshot,
        new.product_code
      ),

      v_zero_sold,

      coalesce(
        new.unit_snapshot,
        ''
      ),

      v_warehouse_location_code,

      v_warehouse_location_code,

      v_invoice.salesperson_staff_id,

      v_invoice.salesperson_name_snapshot,

      v_invoice.invoice_no,

      v_invoice.invoice_no,

      'Automatic ZERO-COST Warehouse Direct Sale',

      now(),

      v_movement_id,

      'OUTFLOW',

      'DIRECT_SALE',

      'WAREHOUSE_ZERO_COST',

      'EXTERNAL',

      'CUSTOMER',

      v_invoice.customer_id,

      v_invoice.customer_name_snapshot,

      v_invoice.customer_id,

      v_invoice.customer_name_snapshot,

      0,

      0,

      coalesce(
        v_location_name,
        v_warehouse_location_code
      ),

      'INVOICE:'
      ||
      new.line_id
      ||
      ':ZERO'

    );


  end if;



  /* ==========================================================
     PURCHASED DIRECT SALE

     WAREHOUSE_GOOD
     →
     EXTERNAL

     PURCHASED SOLD → COGS
     ========================================================== */

  if v_purchased_sold > 0 then


    v_purchase_cost :=

      public.bb_stock_average_cost_internal(
        new.product_code
      );



    v_transaction_id :=

      public.bb_next_prefixed_id(

        'public.stock_activity'::regclass,

        'transaction_id',

        'TRX',

        6

      );



    insert into public.stock_activity(

      transaction_id,

      activity_date,

      activity_type,

      product_code,

      product_name_snapshot,

      qty,

      unit_snapshot,

      location_code,

      from_location_code,

      salesman_staff_id,

      salesman_name_snapshot,

      reference_no,

      related_invoice_no,

      note,

      source_created_at,

      movement_id,

      flow,

      movement_type,

      from_bucket,

      to_bucket,

      source_entity_type,

      source_id,

      source_name,

      customer_id,

      customer_name_snapshot,

      unit_cost,

      line_value,

      location_name_snapshot,

      client_request_id

    )

    values(

      v_transaction_id,

      v_invoice.invoice_date,

      'Stock Out',

      new.product_code,

      coalesce(
        new.product_name_snapshot,
        new.product_code
      ),

      v_purchased_sold,

      coalesce(
        new.unit_snapshot,
        ''
      ),

      v_warehouse_location_code,

      v_warehouse_location_code,

      v_invoice.salesperson_staff_id,

      v_invoice.salesperson_name_snapshot,

      v_invoice.invoice_no,

      v_invoice.invoice_no,

      'Automatic PURCHASED Warehouse Direct Sale',

      now(),

      v_movement_id,

      'OUTFLOW',

      'DIRECT_SALE',

      'WAREHOUSE_GOOD',

      'EXTERNAL',

      'CUSTOMER',

      v_invoice.customer_id,

      v_invoice.customer_name_snapshot,

      v_invoice.customer_id,

      v_invoice.customer_name_snapshot,

      v_purchase_cost,

      round(

        v_purchased_sold
        *
        v_purchase_cost,

        6

      ),

      coalesce(
        v_location_name,
        v_warehouse_location_code
      ),

      'INVOICE:'
      ||
      new.line_id
      ||
      ':PURCHASED'

    );


  end if;



  /* ==========================================================
     SYNC COMPLETE
     ========================================================== */

  update public.sales_stock_sync

  set

    sync_type =
      'DIRECT_SALE',

    status =
      'Synced',

    error_text =
      null,

    synced_at =
      now(),

    updated_at =
      now()

  where invoice_id =
        v_invoice.invoice_id;



  perform
    public.bb_stock_touch_revision_internal();



  return new;


end;

$function$
