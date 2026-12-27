CREATE OR REPLACE FUNCTION public.bb_stock_invoice_line_after_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

declare


  v_invoice
    public.invoices%rowtype;


  v_batch
    public.stock_batches%rowtype;


  v_batch_item
    public.stock_batch_items%rowtype;


  v_available numeric;


  v_movement_id text;

  v_transaction_id text;


  v_location_name text;
  v_warehouse_location_code text := public.bb_stock_default_warehouse_internal();


  v_allocations jsonb;

  v_elem jsonb;


  v_alloc_qty numeric;

  v_alloc_code text;

  v_alloc_total numeric :=
    0;


  v_product_name text;

  v_unit text;


  v_zero_sold numeric;

  v_purchased_sold numeric;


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


  if not public.bb_stock_ready_internal() then

    return new;

  end if;



  select *

  into v_invoice

  from public.invoices

  where invoice_id =
        new.invoice_id;


  if not found then

    return new;

  end if;



  -- BB_MAIN_TRIGGER_DIRECT_SOURCE_SKIP_V1:
  -- Direct Sale source-aware invoices are handled by their dedicated trigger.
  IF v_invoice.batch_id IS NULL AND COALESCE((new.stock_allocation_json->0) ? 'source',false) THEN
    RETURN NEW;
  END IF;

  -- ==========================================================
  -- BATCH SALE
  -- ==========================================================

  if v_invoice.batch_id is not null then


    perform pg_advisory_xact_lock(
      hashtext(
        'BB_STOCK_WRITE'
      )
    );


    select *

    into v_batch

    from public.stock_batches

    where batch_id =
          v_invoice.batch_id

    for update;


    if not found then

      raise exception
        'Linked Batch % was not found',
        v_invoice.batch_id;

    end if;



    if upper(
      coalesce(
        v_batch.status,
        ''
      )
    ) <> 'OPEN'
    then

      raise exception
        'Batch % is % and cannot accept another sale',
        v_batch.batch_id,
        v_batch.status;

    end if;



    select stock_movement_id

    into v_movement_id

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

        v_batch.batch_id,

        'BATCH_SALE',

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
          excluded.batch_number,

        sync_type =
          'BATCH_SALE',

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
      into v_movement_id;


    end if;



    -- ========================================================
    -- ALLOCATION
    -- ========================================================

    if upper(
      coalesce(
        new.entry_type,
        'EXACT'
      )
    ) = 'EXACT'
    then


      if new.product_code is null then

        raise exception
          'Batch Sale requires an exact Product Code';

      end if;


      -- Explicit source allocation only when submitted for an EXACT batch line.
      -- Older invoices without this field retain ZERO_COST_FIRST behavior.
      if new.stock_allocation_json is not null then
        if jsonb_typeof(new.stock_allocation_json)<>'array'
           or jsonb_array_length(new.stock_allocation_json)=0 then
          raise exception 'Invalid exact Batch Stock allocation';
        end if;
        if exists (
          select 1 from jsonb_array_elements(new.stock_allocation_json) e
          group by upper(trim(coalesce(e.value->>'source',''))),trim(coalesce(e.value->>'productCode',''))
          having count(*)>1
        ) then
          raise exception 'Duplicate Batch source allocation for invoice line %',new.line_id;
        end if;
        v_allocations:=new.stock_allocation_json;
      else
      v_allocations :=

        jsonb_build_array(

          jsonb_build_object(

            'productCode',
              new.product_code,

            'qty',
              new.qty

          )

        );
      end if;


    elsif upper(
      new.entry_type
    ) = 'GROUP'
    then


      v_allocations :=
        coalesce(
          new.stock_allocation_json,
          '[]'::jsonb
        );


      if jsonb_typeof(
        v_allocations
      ) <> 'array'

      or

      jsonb_array_length(
        v_allocations
      ) = 0

      then

        raise exception
          'Batch Group line % has no stock allocation',
          new.line_id;

      end if;


    else


      raise exception
        'Unsupported Batch Sale line type %',
        new.entry_type;


    end if;



    -- ========================================================
    -- EACH EXACT PRODUCT
    -- ========================================================

    for v_elem in

      select value

      from jsonb_array_elements(
        v_allocations
      )

    loop


      v_alloc_code :=
        nullif(
          trim(
            coalesce(
              v_elem->>'productCode',
              ''
            )
          ),
          ''
        );


      v_alloc_qty :=
        coalesce(
          nullif(
            v_elem->>'qty',
            ''
          )::numeric,
          0
        );



      if v_alloc_code is null

         or

         v_alloc_qty <= 0

      then

        raise exception
          'Invalid Batch stock allocation on line %',
          new.line_id;

      end if;



      v_alloc_total :=
        v_alloc_total
        +
        v_alloc_qty;



      select *

      into v_batch_item

      from public.stock_batch_items

      where batch_id =
            v_batch.batch_id

        and product_code =
            v_alloc_code

      for update;



      if not found then

        raise exception
          'Product % is not available in Batch %',
          v_alloc_code,
          v_batch.batch_id;

      end if;



      v_available :=

        v_batch_item.purchased_pending_qty_snapshot

        +

        v_batch_item.zero_cost_pending_qty_snapshot;



      if v_alloc_qty >
         v_available
         +
         0.000001
      then

        raise exception
          '%: Invoice Qty % is greater than Batch % remaining %',
          v_alloc_code,
          v_alloc_qty,
          v_batch.batch_id,
          v_available;

      end if;



      if v_elem ? 'source' then
        if upper(trim(v_elem->>'source')) not in ('PURCHASED','ZERO_COST') then
          raise exception 'Unsupported Batch stock source for %',v_alloc_code;
        end if;
        if coalesce(v_elem->>'qty','')='' or v_alloc_qty<=0 then
          raise exception 'Batch source allocation quantity must be positive';
        end if;
        v_zero_sold:=case when upper(trim(v_elem->>'source'))='ZERO_COST' then v_alloc_qty else 0 end;
        v_purchased_sold:=case when upper(trim(v_elem->>'source'))='PURCHASED' then v_alloc_qty else 0 end;
        if v_zero_sold>v_batch_item.zero_cost_pending_qty_snapshot+0.000001 then
          raise exception '%: Zero-Cost Batch stock insufficient',v_alloc_code;
        end if;
      else
      -- ZERO-COST FIRST

      v_zero_sold :=

        least(

          v_alloc_qty,

          greatest(
            v_batch_item.zero_cost_pending_qty_snapshot,
            0
          )

        );



      v_purchased_sold :=

        greatest(

          v_alloc_qty
          -
          v_zero_sold,

          0

        );



      end if;

      if v_purchased_sold >
         v_batch_item.purchased_pending_qty_snapshot
         +
         0.000001
      then

        raise exception
          '%: Purchased Batch source balance is insufficient',
          v_alloc_code;

      end if;



      update public.stock_batch_items

      set

        pending_qty_snapshot =
          greatest(
            pending_qty_snapshot
            -
            v_alloc_qty,
            0
          ),


        zero_cost_pending_qty_snapshot =
          greatest(
            zero_cost_pending_qty_snapshot
            -
            v_zero_sold,
            0
          ),


        purchased_pending_qty_snapshot =
          greatest(
            purchased_pending_qty_snapshot
            -
            v_purchased_sold,
            0
          ),


        sold_qty_snapshot =
          sold_qty_snapshot
          +
          v_alloc_qty,


        zero_cost_sold_qty_snapshot =
          zero_cost_sold_qty_snapshot
          +
          v_zero_sold,


        purchased_sold_qty_snapshot =
          purchased_sold_qty_snapshot
          +
          v_purchased_sold,


        source_updated_at =
          now(),


        updated_at =
          now()


      where batch_id =
            v_batch.batch_id

        and product_code =
            v_alloc_code;



      select

        coalesce(
          p.product_name,
          v_alloc_code
        ),

        coalesce(
          p.unit,
          ''
        )

      into
        v_product_name,
        v_unit

      from public.products p

      where p.product_code =
            v_alloc_code;



      -- ======================================================
      -- ZERO-COST SALE
      -- ======================================================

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

          batch_id,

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

          v_batch.batch_id,

          v_invoice.invoice_date,
          'Stock Out',

          v_alloc_code,
          coalesce(
            v_product_name,
            v_alloc_code
          ),

          v_zero_sold,

          v_unit,

          v_batch.location_code,
          v_batch.location_code,

          v_batch.salesman_staff_id,
          v_batch.salesman_name_snapshot,

          v_invoice.invoice_no,
          v_invoice.invoice_no,

          'Automatic Batch Sale · ZERO-COST FIRST',

          now(),

          v_movement_id,

          'OUTFLOW',
          'BATCH_SALE',

          'BATCH_ZERO_COST',
          'EXTERNAL',

          'CUSTOMER',

          v_invoice.customer_id,
          v_invoice.customer_name_snapshot,

          v_invoice.customer_id,
          v_invoice.customer_name_snapshot,

          0,
          0,

          coalesce(
            v_batch.location_name_snapshot,
            v_batch.location_code
          ),

          'BATCH-INVOICE:'
          ||
          new.line_id
          ||
          ':'
          ||
          v_alloc_code
          ||
          ':ZERO'

        );


      end if;



      -- ======================================================
      -- PURCHASED SALE
      -- ======================================================

      if v_purchased_sold > 0 then


        v_purchase_cost :=

          public.bb_stock_average_cost_internal(
            v_alloc_code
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

          batch_id,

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

          v_batch.batch_id,

          v_invoice.invoice_date,
          'Stock Out',

          v_alloc_code,
          coalesce(
            v_product_name,
            v_alloc_code
          ),

          v_purchased_sold,

          v_unit,

          v_batch.location_code,
          v_batch.location_code,

          v_batch.salesman_staff_id,
          v_batch.salesman_name_snapshot,

          v_invoice.invoice_no,
          v_invoice.invoice_no,

          'Automatic Batch Sale · PURCHASED AFTER ZERO-COST',

          now(),

          v_movement_id,

          'OUTFLOW',
          'BATCH_SALE',

          'BATCH_PENDING',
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
            v_batch.location_name_snapshot,
            v_batch.location_code
          ),

          'BATCH-INVOICE:'
          ||
          new.line_id
          ||
          ':'
          ||
          v_alloc_code
          ||
          ':PURCHASED'

        );


      end if;


    end loop;



    if abs(
      v_alloc_total
      -
      new.qty
    ) > 0.000001
    then

      raise exception
        'Batch stock allocation % does not match Invoice line Qty %',
        v_alloc_total,
        new.qty;

    end if;



    update public.stock_batches

    set

      sold_qty =

        (

          select coalesce(
            sum(
              sold_qty_snapshot
            ),
            0
          )

          from public.stock_batch_items

          where batch_id =
                v_batch.batch_id

        ),


      updated_at =
        now(),


      source_updated_at =
        now()


    where batch_id =
          v_batch.batch_id;



    perform public.bb_stock_refresh_batch_status_internal(
      v_batch.batch_id
    );



    update public.sales_stock_sync

    set

      sync_type =
        'BATCH_SALE',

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



    perform public.bb_stock_touch_revision_internal();


    return new;


  end if;



  -- ==========================================================
  -- LEGACY BATCH NUMBER REFERENCE
  -- ==========================================================

  if nullif(
    trim(
      coalesce(
        v_invoice.batch_number,
        ''
      )
    ),
    ''
  ) is not null
  then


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

      v_invoice.batch_number,

      'LEGACY_BATCH_REFERENCE',

      'Tracked',

      null,

      null,

      now(),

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
        excluded.batch_number,

      sync_type =
        'LEGACY_BATCH_REFERENCE',

      status =
        'Tracked',

      error_text =
        null,

      synced_at =
        now(),

      updated_at =
        now();


    return new;


  end if;



  -- ==========================================================
  -- DIRECT SALE
  --
  -- Direct sale remains PURCHASED Warehouse only.
  -- Genuine Zero-Cost must first be released to a Batch.
  -- ==========================================================

  if upper(
    coalesce(
      new.entry_type,
      'EXACT'
    )
  ) <> 'EXACT'

  or

  new.product_code is null

  then

    raise exception
      'Direct Sale Stock requires an exact Product Code';

  end if;



  perform pg_advisory_xact_lock(
    hashtext(
      'BB_STOCK_WRITE'
    )
  );



  v_available :=

    public.bb_stock_warehouse_purchased_qty_internal(
      new.product_code
    );



  if new.qty >
     v_available
     +
     0.000001
  then

    raise exception
      '%: Invoice Qty % is greater than Purchased Warehouse Stock %',
      coalesce(
        new.product_name_snapshot,
        new.product_code
      ),
      new.qty,
      v_available;

  end if;



  select stock_movement_id

  into v_movement_id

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
    into v_movement_id;


  end if;



  v_transaction_id :=

    public.bb_next_prefixed_id(

      'public.stock_activity'::regclass,

      'transaction_id',

      'TRX',

      6

    );



  select location_name

  into v_location_name

  from public.locations

  where location_code =
        v_warehouse_location_code;



  v_purchase_cost :=

    public.bb_stock_average_cost_internal(
      new.product_code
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

    new.qty,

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

    'Automatic Purchased Stock Direct Sale from Supabase Invoice',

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
      new.qty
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

  );



  update public.sales_stock_sync

  set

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



  perform public.bb_stock_touch_revision_internal();


  return new;


end;

$function$
