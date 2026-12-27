CREATE OR REPLACE FUNCTION public.bb_stock_receive_damage_exchange(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

declare

  v_request_id text :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'requestId',
          ''
        )
      ),
      ''
    );

  v_existing
    public.stock_movement_requests%rowtype;

  v_activity_date date :=
    coalesce(
      nullif(
        p_payload ->> 'activityDate',
        ''
      )::date,
      current_date
    );

  v_location_code text :=
    coalesce(

      nullif(
        trim(
          coalesce(
            p_payload ->> 'locationCode',
            ''
          )
        ),
        ''
      ),

      nullif(
        trim(
          coalesce(
            p_payload ->> 'warehouseLocationCode',
            ''
          )
        ),
        ''
      ),

      public.bb_stock_default_warehouse_internal()

    );

  v_location_name text;

  v_controller_id text :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'inventoryControllerStaffId',
          ''
        )
      ),
      ''
    );

  v_controller_name text;

  v_reference_no text :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'referenceNo',
          ''
        )
      ),
      ''
    );

  v_note text :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'note',
          ''
        )
      ),
      ''
    );

  v_items jsonb :=
    coalesce(
      p_payload -> 'items',
      '[]'::jsonb
    );

  v_item jsonb;

  v_exchange_item_id bigint;

  v_exchange
    public.stock_damage_exchange_items%rowtype;

  v_receive_qty numeric;

  v_remaining_qty numeric;


  /* -------------------------------------------------------
     Replacement SKU
     ------------------------------------------------------- */

  v_replacement_code text;

  v_replacement_name text;

  v_replacement_unit text;

  v_original_group text;

  v_replacement_group text;

  v_group_name text;

  v_received_unit_cost numeric;
  v_documented_damage_cost numeric;

  v_line_value numeric;


  v_transaction_id text;

  v_movement_id text;

  v_revision text;

  v_lines jsonb :=
    '[]'::jsonb;

  v_deltas jsonb :=
    '[]'::jsonb;

  v_total_qty numeric :=
    0;

  v_total_value numeric :=
    0;

  v_response jsonb;

  v_seen_ids bigint[] :=
    array[]::bigint[];


begin


  /* =======================================================
     PERMISSION
     ======================================================= */

  if
    not public.bb_is_active_user()

    or

    not public.bb_stock_keyin_route_access('create')

  then

    raise exception
      'Stock Management create access denied';

  end if;


  if
    not public.bb_stock_ready_internal()
  then

    raise exception
      'Stock Supabase cutover is not ready yet';

  end if;


  /* =======================================================
     STOCK WRITE LOCK
     ======================================================= */

  perform
    pg_advisory_xact_lock(
      hashtext(
        'BB_STOCK_WRITE'
      )
    );


  /* =======================================================
     REQUEST ID
     ======================================================= */

  if v_request_id is null then

    v_request_id :=
      'STKREQ-'
      ||
      to_char(
        clock_timestamp()
          at time zone
          'Asia/Phnom_Penh',
        'YYYYMMDDHH24MISSMS'
      )
      ||
      '-'
      ||
      substr(
        md5(
          random()::text
        ),
        1,
        6
      );

  end if;


  /* =======================================================
     IDEMPOTENCY
     ======================================================= */

  select *
  into v_existing

  from
    public.stock_movement_requests

  where
    request_id =
    v_request_id;


  if found then

    return
      v_existing.response_payload

      ||

      jsonb_build_object(
        'duplicate',
        true,
        'requestId',
        v_request_id
      );

  end if;


  /* =======================================================
     LOCATION
     ======================================================= */

  if not exists (

    select 1

    from public.locations

    where
      location_code =
      v_location_code

      and active = true

  ) then

    raise exception
      'Stock Location % is not active',
      v_location_code;

  end if;


  if
    not public.bb_has_location_access(
      v_location_code
    )
  then

    raise exception
      'Stock Location access denied';

  end if;


  select location_name
  into v_location_name

  from public.locations

  where
    location_code =
    v_location_code;


  /* =======================================================
     INVENTORY CONTROLLER
     ======================================================= */

  if
    v_controller_id is not null
  then

    select staff_name
    into v_controller_name

    from public.staff

    where
      staff_id =
      v_controller_id

      and lower(
        coalesce(
          status,
          'active'
        )
      ) = 'active';


    if not found then

      raise exception
        'Inventory Controller was not found or is inactive';

    end if;

  end if;


  /* =======================================================
     REQUIRE ITEMS
     ======================================================= */

  if
    jsonb_typeof(
      v_items
    ) <> 'array'

    or

    jsonb_array_length(
      v_items
    ) = 0

  then

    raise exception
      'Add at least one Exchange Product';

  end if;


  /* =======================================================
     VALIDATE ALL ITEMS FIRST
     ======================================================= */

  for v_item in

    select value
    from jsonb_array_elements(
      v_items
    )

  loop


    /* -----------------------------------------------------
       Exchange Item
       ----------------------------------------------------- */

    v_exchange_item_id :=
      nullif(
        v_item ->> 'exchangeItemId',
        ''
      )::bigint;


    if
      v_exchange_item_id is null
    then

      raise exception
        'Exchange Item ID is required';

    end if;


    if
      v_exchange_item_id =
      any(v_seen_ids)
    then

      raise exception
        'Exchange Item % was added more than once',
        v_exchange_item_id;

    end if;


    v_seen_ids :=
      array_append(
        v_seen_ids,
        v_exchange_item_id
      );


    select *
    into v_exchange

    from
      public.stock_damage_exchange_items

    where
      exchange_item_id =
      v_exchange_item_id

    for update;


    if not found then

      raise exception
        'Exchange Item % was not found',
        v_exchange_item_id;

    end if;


    /* -----------------------------------------------------
       Remaining Exchange Qty
       ----------------------------------------------------- */

    v_remaining_qty :=
      v_exchange.exchange_qty
      -
      v_exchange.received_qty;


    if
      v_remaining_qty <= 0.000001
    then

      raise exception
        '% is already fully received',
        v_exchange.product_name_snapshot;

    end if;


    v_receive_qty :=
      coalesce(
        nullif(
          v_item ->> 'qty',
          ''
        )::numeric,
        0
      );


    if
      v_receive_qty <= 0
    then

      raise exception
        '%: Receive Qty must be greater than 0',
        v_exchange.product_name_snapshot;

    end if;


    if
      v_receive_qty >
      v_remaining_qty
      +
      0.000001
    then

      raise exception
        '%: Receive Qty % is greater than Exchange Remaining %',
        v_exchange.product_name_snapshot,
        v_receive_qty,
        v_remaining_qty;

    end if;


    /* -----------------------------------------------------
       Replacement SKU

       Backward compatible:
       if frontend sends nothing,
       use original SKU.
       ----------------------------------------------------- */

    v_replacement_code :=
      coalesce(

        nullif(
          trim(
            coalesce(
              v_item ->> 'replacementProductCode',
              ''
            )
          ),
          ''
        ),

        v_exchange.product_code

      );


    /* -----------------------------------------------------
       Replacement Product must exist and be active
       ----------------------------------------------------- */

    select
      p.product_name,
      coalesce(
        p.unit,
        ''
      )

    into
      v_replacement_name,
      v_replacement_unit

    from public.products p

    where
      p.product_code =
      v_replacement_code

      and
      p.active = true;


    if not found then

      raise exception
        'Replacement Product % was not found or is inactive',
        v_replacement_code;

    end if;


    /* -----------------------------------------------------
       SAME SKU always allowed
       ----------------------------------------------------- */

    if
      v_replacement_code
      <>
      v_exchange.product_code

    then


      /* ---------------------------------------------------
         Find original SKU Product Group
         --------------------------------------------------- */

      v_original_group :=
        null;

      v_group_name :=
        null;


      select
        m.group_code,
        g.group_name

      into
        v_original_group,
        v_group_name

      from
        public.product_group_mapping m

      left join
        public.product_groups g
          on g.group_code =
             m.group_code

      where
        m.product_code =
        v_exchange.product_code

        and
        m.use_group = true

        and
        lower(
          coalesce(
            m.status,
            'active'
          )
        ) = 'active'

      limit 1;


      /* ---------------------------------------------------
         Original product without active group:
         Different SKU NOT allowed
         --------------------------------------------------- */

      if
        v_original_group is null
      then

        raise exception
          '% has no active Product Group. Replacement must use the same SKU %',
          v_exchange.product_name_snapshot,
          v_exchange.product_code;

      end if;


      /* ---------------------------------------------------
         Find replacement SKU Product Group
         --------------------------------------------------- */

      v_replacement_group :=
        null;


      select
        m.group_code

      into
        v_replacement_group

      from
        public.product_group_mapping m

      where
        m.product_code =
        v_replacement_code

        and
        m.use_group = true

        and
        lower(
          coalesce(
            m.status,
            'active'
          )
        ) = 'active'

      limit 1;


      /* ---------------------------------------------------
         Different Product Group BLOCKED
         --------------------------------------------------- */

      if
        v_replacement_group is null

        or

        v_replacement_group
        <>
        v_original_group

      then

        raise exception
          'Replacement Product % must belong to the same Product Group as %',
          v_replacement_code,
          v_exchange.product_code;

      end if;


    end if;


  end loop;


  /* =======================================================
     CREATE ONE STOCK MOVEMENT
     ======================================================= */

  v_movement_id :=
    public.bb_next_prefixed_id(

      'public.stock_activity'::regclass,

      'movement_id',

      'STK',

      6

    );


  /* =======================================================
     SAVE RECEIVING ITEMS
     ======================================================= */

  for v_item in

    select value
    from jsonb_array_elements(
      v_items
    )

  loop


    v_exchange_item_id :=
      (
        v_item ->> 'exchangeItemId'
      )::bigint;


    select *
    into v_exchange

    from
      public.stock_damage_exchange_items

    where
      exchange_item_id =
      v_exchange_item_id

    for update;


    v_receive_qty :=
      (
        v_item ->> 'qty'
      )::numeric;


    /* -----------------------------------------------------
       Actual Replacement SKU
       ----------------------------------------------------- */

    v_replacement_code :=
      coalesce(

        nullif(
          trim(
            coalesce(
              v_item ->> 'replacementProductCode',
              ''
            )
          ),
          ''
        ),

        v_exchange.product_code

      );


    select
      p.product_name,
      coalesce(
        p.unit,
        ''
      )

    into
      v_replacement_name,
      v_replacement_unit

    from public.products p

    where
      p.product_code =
      v_replacement_code

      and p.active = true;


    /* -----------------------------------------------------
       Get Product Group for response/audit
       ----------------------------------------------------- */

    v_original_group :=
      null;

    v_group_name :=
      null;


    select
      m.group_code,
      g.group_name

    into
      v_original_group,
      v_group_name

    from
      public.product_group_mapping m

    left join
      public.product_groups g
        on g.group_code =
           m.group_code

    where
      m.product_code =
      v_exchange.product_code

      and
      m.use_group = true

      and
      lower(
        coalesce(
          m.status,
          'active'
        )
      ) = 'active'

    limit 1;


    /* -----------------------------------------------------
       Received SKU Cost

       Use current average cost of actual SKU.
       If no current cost exists,
       fall back to original damaged cost.
       ----------------------------------------------------- */


    -- BB_DAMAGE_EXCHANGE_DOCUMENTED_COST_20261103: the original damaged purchased
    -- stock determines the replacement's carried inventory cost, not current AVG.
    SELECT CASE
      WHEN count(*)>0 AND
           abs(coalesce(sum(a.allocated_qty),0)-v_exchange.exchange_qty)<=0.000001
      THEN round(sum(a.allocated_qty*d.unit_cost)/
                 nullif(sum(a.allocated_qty),0),6)
      ELSE NULL END
      INTO v_documented_damage_cost
    FROM public.stock_damage_clear_allocations a
    JOIN public.stock_activity d ON d.transaction_id=a.damage_transaction_id
    WHERE a.clear_transaction_id=v_exchange.clearance_transaction_id
      AND a.product_code=v_exchange.product_code
      AND d.product_code=v_exchange.product_code
      AND coalesce(d.unit_cost,0)>=0;

    IF coalesce(v_documented_damage_cost,0)>0 THEN
      v_received_unit_cost:=v_documented_damage_cost;
    ELSIF coalesce(v_exchange.unit_cost,0)>0 THEN
      v_received_unit_cost:=v_exchange.unit_cost;
    ELSE
      RAISE EXCEPTION 'Damage Exchange %: original damaged purchased cost unavailable or zero; review stock source before receiving',
        v_exchange.exchange_item_id;
    END IF;

    v_line_value :=
      round(
        v_receive_qty
        *
        v_received_unit_cost,
        2
      );


    v_transaction_id :=
      public.bb_next_prefixed_id(

        'public.stock_activity'::regclass,

        'transaction_id',

        'TRX',

        6

      );


    /* =====================================================
       STOCK ACTIVITY

       IMPORTANT:
       product_code = ACTUAL received SKU
       source_id    = original Exchange Item
       source_name  = original Clearance Movement
       ===================================================== */

    insert into
    public.stock_activity (

      transaction_id,

      activity_date,

      activity_type,

      product_code,

      product_name_snapshot,

      qty,

      unit_snapshot,

      location_code,

      from_location_code,

      to_location_code,

      inventory_controller_staff_id,

      inventory_controller_name_snapshot,

      reference_no,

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

      damage_source,

      unit_cost,

      line_value,

      location_name_snapshot,

      client_request_id

    )

    values (

      v_transaction_id,

      v_activity_date,

      'Damaged Stock Exchange Received',

      v_replacement_code,

      v_replacement_name,

      v_receive_qty,

      v_replacement_unit,

      v_location_code,

      null,

      v_location_code,

      v_controller_id,

      v_controller_name,

      v_reference_no,

      v_note,

      now(),

      v_movement_id,

      'INFLOW',

      'DAMAGE_EXCHANGE_RECEIVE',

      'EXCHANGE_PENDING',

      'WAREHOUSE_GOOD',

      'DAMAGE_EXCHANGE',

      v_exchange.exchange_item_id::text,

      v_exchange.clearance_movement_id,

      'EXCHANGE_RECEIVED',

      v_received_unit_cost,

      v_line_value,

      coalesce(
        v_location_name,
        v_location_code
      ),

      v_request_id

    );


    /* =====================================================
       UPDATE EXCHANGE PENDING
       ===================================================== */

    update
      public.stock_damage_exchange_items

    set

      /* BB_DAMAGE_EXCHANGE_HEADER_VALUE_20261103 */
      unit_cost = v_received_unit_cost,
      exchange_value = round(v_exchange.exchange_qty * v_received_unit_cost, 2),

      received_qty =
        received_qty
        +
        v_receive_qty,

      status =
        case

          when
            received_qty
            +
            v_receive_qty
            >=
            exchange_qty
            -
            0.000001

          then
            'COMPLETED'

          else
            'PARTIAL'

        end,

      updated_at =
        now()

    where
      exchange_item_id =
      v_exchange.exchange_item_id;


    /* =====================================================
       RESPONSE LINE
       ===================================================== */

    v_lines :=
      v_lines

      ||

      jsonb_build_array(

        jsonb_build_object(

          'transactionId',
          v_transaction_id,

          'exchangeItemId',
          v_exchange.exchange_item_id,

          'clearanceMovementId',
          v_exchange.clearance_movement_id,

          'originalProductCode',
          v_exchange.product_code,

          'originalProductName',
          v_exchange.product_name_snapshot,

          'replacementProductCode',
          v_replacement_code,

          'replacementProductName',
          v_replacement_name,

          'productGroupCode',
          coalesce(
            v_original_group,
            ''
          ),

          'productGroupName',
          coalesce(
            v_group_name,
            ''
          ),

          'qty',
          v_receive_qty,

          'unit',
          v_replacement_unit,

          'originalUnitCost',
          round(
            coalesce(
              v_exchange.unit_cost,
              0
            ),
            6
          ),

          'receivedUnitCost',
          round(
            v_received_unit_cost,
            6
          ),

          'lineValue',
          v_line_value,

          'fromBucket',
          'EXCHANGE_PENDING',

          'toBucket',
          'WAREHOUSE_GOOD'

        )

      );


    /* =====================================================
       STOCK DELTA
       ===================================================== */

    v_deltas :=
      v_deltas

      ||

      jsonb_build_array(

        jsonb_build_object(

          'productCode',
          v_replacement_code,

          'productName',
          v_replacement_name,

          'warehouseDelta',
          v_receive_qty,

          'batchPendingDelta',
          0,

          'damagedDelta',
          0,

          'totalGoodDelta',
          v_receive_qty

        )

      );


    v_total_qty :=
      v_total_qty
      +
      v_receive_qty;


    v_total_value :=
      v_total_value
      +
      v_line_value;


  end loop;


  /* =======================================================
     REVISION
     ======================================================= */

  v_revision :=
    public.bb_stock_touch_revision_internal();


  /* =======================================================
     RESPONSE
     ======================================================= */

  v_response :=
    jsonb_build_object(

      'success',
      true,

      'version',
      'DAMAGE-EXCHANGE-RECEIVE-V2',

      'revision',
      v_revision,

      'requestId',
      v_request_id,

      'movementId',
      v_movement_id,

      'flow',
      'INFLOW',

      'movementType',
      'DAMAGE_EXCHANGE_RECEIVE',

      'activityDate',
      v_activity_date::text,

      'locationCode',
      v_location_code,

      'locationName',
      coalesce(
        v_location_name,
        v_location_code
      ),

      'totalQty',
      round(
        v_total_qty,
        6
      ),

      'totalValue',
      round(
        v_total_value,
        2
      ),

      'lines',
      v_lines,

      'deltas',
      v_deltas,

      'message',
      'Damaged Stock Exchange received successfully.'

    );


  /* =======================================================
     IDEMPOTENCY RECORD
     ======================================================= */

  insert into
  public.stock_movement_requests (

    request_id,

    movement_id,

    response_payload,

    created_by

  )

  values (

    v_request_id,

    v_movement_id,

    v_response,

    auth.uid()

  );


  return
    v_response;


end;

$function$
