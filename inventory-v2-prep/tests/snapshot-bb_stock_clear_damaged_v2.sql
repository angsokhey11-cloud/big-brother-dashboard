CREATE OR REPLACE FUNCTION public.bb_stock_clear_damaged_v2(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

declare


  /* =======================================================
     CLEARANCE TYPE
     ======================================================= */

  v_type text :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'clearanceType',
          ''
        )
      ),
      ''
    );


  v_type_label text;



  /* =======================================================
     CLIENT / SUPPLIER
     ======================================================= */

  v_client_id text :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'clientId',
          ''
        )
      ),
      ''
    );


  v_client_name text;



  /* =======================================================
     DOCUMENTS
     ======================================================= */

  v_exchange_document_no text :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'exchangeDocumentNo',
          ''
        )
      ),
      ''
    );


  v_recovery_document_no text :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'recoveryDocumentNo',
          ''
        )
      ),
      ''
    );



  /* =======================================================
     MOVEMENT
     ======================================================= */

  v_result jsonb;

  v_movement_id text;

  v_activity record;

  v_allocation_result jsonb;


begin


  /* =======================================================
     REQUIRE CLEARANCE TYPE
     ======================================================= */

  if
    v_type is null
  then

    raise exception
      'Damaged Stock clearance type is required';

  end if;



  /* =======================================================
     VALIDATE CLEARANCE TYPE
     ======================================================= */

  select
    label

  into
    v_type_label

  from
    public.stock_damage_clearance_types

  where

    type_code =
      v_type

    and

    active =
      true;


  if
    not found
  then

    raise exception
      'Damaged Stock clearance type % is not active',
      v_type;

  end if;



  /* =======================================================
     CLIENT REQUIRED FOR:
     - CLIENT BUY BACK
     - EXCHANGE FOR GOOD PRODUCTS
     ======================================================= */

  if
    v_type in (
      'CLIENT_BUY_BACK',
      'EXCHANGE_FOR_GOOD_PRODUCTS'
    )
  then


    if
      v_client_id is null
    then

      raise exception
        'Select the Client / Supplier for this Damaged Stock clearance';

    end if;


    /* -----------------------------------------------------
       Validate Client Master
       ----------------------------------------------------- */

    select
      c.client_name

    into
      v_client_name

    from
      public.clients c

    where

      c.client_id =
        v_client_id

      and

      lower(
        trim(
          coalesce(
            c.status,
            'active'
          )
        )
      ) =
        'active';


    if
      not found
    then

      raise exception
        'Client / Supplier % was not found or is inactive',
        v_client_id;

    end if;


  else


    v_client_id =
      null;


    v_client_name =
      null;


  end if;



  /* =======================================================
     EXCHANGE DOCUMENT
     ======================================================= */

  if
    v_type =
      'EXCHANGE_FOR_GOOD_PRODUCTS'
  then


    if
      v_exchange_document_no
      is null
    then

      raise exception
        'Exchange Document No. is required';

    end if;


    v_recovery_document_no =
      null;


  end if;



  /* =======================================================
     CLIENT BUY BACK RECOVERY DOCUMENT
     ======================================================= */

  if
    v_type =
      'CLIENT_BUY_BACK'
  then


    if
      v_recovery_document_no
      is null
    then

      raise exception
        'Recovery Document No. is required for Client Buy Back';

    end if;


    v_exchange_document_no =
      null;


  end if;



  /* =======================================================
     DEDUCT AS COST
     ======================================================= */

  if
    v_type =
      'DEDUCT_AS_COST'
  then


    v_client_id =
      null;


    v_client_name =
      null;


    v_exchange_document_no =
      null;


    v_recovery_document_no =
      null;


  end if;



  /* =======================================================
     EXISTING DAMAGED -> CLEARED MOVEMENT
     ======================================================= */

  /* BB_DAMAGE_CLEAR_SOURCE_ROUTING_V1 */
IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(p_payload->'items','[]'::jsonb)) x
  WHERE x ? 'purchasedQty' OR x ? 'zeroCostQty') THEN
  v_result:=public.bb_stock_clear_damaged_sources_v1(p_payload);
ELSE
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(p_payload->'items','[]'::jsonb)) x
     WHERE public.bb_stock_damaged_source_available_v1(x->>'productCode','ZERO_COST')>0) THEN
    RAISE EXCEPTION 'Damaged stock includes Zero-Cost: select exact source before clearing';
  END IF;
  v_result:=public.bb_stock_clear_damaged(p_payload);
END IF;


  v_movement_id :=
    nullif(
      trim(
        coalesce(
          v_result ->> 'movementId',
          ''
        )
      ),
      ''
    );



  /* =======================================================
     SAVE CLEARANCE CLASSIFICATION + CLIENT SNAPSHOT
     ======================================================= */

  if
    v_movement_id is not null
  then


    update
      public.stock_activity

    set

      damage_clearance_type =
        v_type,

      client_id =
        v_client_id,

      client_name_snapshot =
        v_client_name,

      updated_at =
        now()

    where

      movement_id =
        v_movement_id

      and

      upper(
        coalesce(
          movement_type,
          ''
        )
      ) =
        'DAMAGE_CLEAR';



    /* =====================================================
       REQUEST AUDIT
       ===================================================== */

    update
      public.stock_movement_requests

    set

      response_payload =

        coalesce(
          response_payload,
          '{}'::jsonb
        )

        ||

        jsonb_build_object(

          'clearanceType',
          v_type,

          'clearanceTypeLabel',
          v_type_label,

          'clientId',
          coalesce(
            v_client_id,
            ''
          ),

          'clientName',
          coalesce(
            v_client_name,
            ''
          ),

          'exchangeDocumentNo',
          coalesce(
            v_exchange_document_no,
            ''
          ),

          'recoveryDocumentNo',
          coalesce(
            v_recovery_document_no,
            ''
          )

        )

    where
      movement_id =
        v_movement_id;



    /* =====================================================
       FIFO DAMAGE ALLOCATION
       ===================================================== */

    for v_activity in

      select
        transaction_id

      from
        public.stock_activity

      where

        movement_id =
          v_movement_id

        and

        upper(
          coalesce(
            movement_type,
            ''
          )
        ) =
          'DAMAGE_CLEAR'

      order by
        created_at,
        transaction_id

    loop


      v_allocation_result :=

        public
          .bb_stock_allocate_damage_clearance_internal(
            v_activity.transaction_id
          );


    end loop;


  end if;




  /* BB_DAMAGE_CLEAR_SOURCE_COST_20261103
     Zero-Cost origin stays $0 when damaged goods are later cleared.
     Purchased origin preserves documented damage unit cost.
     Only clearances containing an explicitly Zero-Cost damaged source
     take this path; all legacy purchased-only clearances are unchanged. */
  IF v_movement_id IS NOT NULL AND (EXISTS (
    SELECT 1 FROM public.stock_damage_clear_allocations al
    JOIN public.stock_activity damage ON damage.transaction_id=al.damage_transaction_id
    WHERE al.clear_movement_id=v_movement_id
      AND upper(coalesce(damage.from_bucket,'')) IN ('WAREHOUSE_ZERO_COST','BATCH_ZERO_COST')
  ) OR EXISTS(SELECT 1 FROM public.stock_activity c WHERE c.movement_id=v_movement_id
    AND c.source_entity_type='BB_DAMAGE_CLEAR_SOURCE')) THEN
    IF EXISTS (SELECT 1 FROM public.stock_damage_clear_allocations a
    JOIN public.stock_activity c ON c.transaction_id=a.clear_transaction_id
    JOIN public.stock_activity d ON d.transaction_id=a.damage_transaction_id
    WHERE a.clear_movement_id=v_movement_id
      AND c.source_entity_type='BB_DAMAGE_CLEAR_SOURCE' AND c.source_id='PURCHASED'
      AND coalesce(d.unit_cost,0)<=0) THEN
      RAISE EXCEPTION 'Purchased damaged stock has no documented unit cost';
    END IF;
    WITH documented_cost AS (
      SELECT al.clear_transaction_id,
             sum(al.allocated_qty) as source_qty,
             sum(al.allocated_qty *
               CASE WHEN upper(coalesce(damage.from_bucket,'')) IN
                    ('WAREHOUSE_ZERO_COST','BATCH_ZERO_COST')
                    THEN 0
                    ELSE coalesce(damage.unit_cost,public.bb_stock_average_cost_internal(damage.product_code),0)
               END) as source_value
      FROM public.stock_damage_clear_allocations al
      JOIN public.stock_activity damage ON damage.transaction_id=al.damage_transaction_id
      WHERE al.clear_movement_id=v_movement_id
      GROUP BY al.clear_transaction_id
    )
    UPDATE public.stock_activity cleared
    SET unit_cost=round(documented_cost.source_value/nullif(documented_cost.source_qty,0),6),
        line_value=round(documented_cost.source_value,2),
        updated_at=now()
    FROM documented_cost
    WHERE cleared.transaction_id=documented_cost.clear_transaction_id
      AND abs(cleared.qty-documented_cost.source_qty)<=0.000001;

    v_result:=jsonb_set(v_result,'{totalValue}',
      to_jsonb(coalesce((SELECT round(sum(line_value),2) FROM public.stock_activity
                         WHERE movement_id=v_movement_id AND movement_type='DAMAGE_CLEAR'),0)));

    v_result:=jsonb_set(v_result,'{lines}',
      coalesce((SELECT jsonb_agg(item.row_json ||
        jsonb_build_object('unitCost',round(c.unit_cost,6),
                           'lineValue',round(c.line_value,2)) ORDER BY item.ordinal)
        FROM jsonb_array_elements(v_result->'lines') WITH ORDINALITY AS item(row_json,ordinal)
        JOIN public.stock_activity c ON c.transaction_id=item.row_json->>'transactionId'), '[]'::jsonb));

    UPDATE public.stock_movement_requests
    SET response_payload=coalesce(response_payload,'{}'::jsonb) ||
      jsonb_build_object('totalValue',v_result->'totalValue','lines',v_result->'lines')
    WHERE movement_id=v_movement_id;
  END IF;

  /* =======================================================
     EXCHANGE FOR GOOD PRODUCTS
     CREATE EXCHANGE PENDING
     ======================================================= */

  if

    v_type =
      'EXCHANGE_FOR_GOOD_PRODUCTS'

    and

    v_movement_id is not null

  then


    for v_activity in


      select

        transaction_id,

        movement_id,

        activity_date,

        product_code,

        coalesce(
          product_name_snapshot,
          product_code
        )
          as product_name,

        coalesce(
          unit_snapshot,
          ''
        )
          as unit,

        qty,

        coalesce(
          unit_cost,
          0
        )
          as unit_cost,

        coalesce(
          line_value,
          qty *
          coalesce(
            unit_cost,
            0
          )
        )
          as line_value,

        reference_no,

        note


      from
        public.stock_activity

      where

        movement_id =
          v_movement_id

        and

        upper(
          coalesce(
            movement_type,
            ''
          )
        ) =
          'DAMAGE_CLEAR'


    loop


      insert into
      public.stock_damage_exchange_items (

        clearance_movement_id,

        clearance_transaction_id,

        clearance_date,

        product_code,

        product_name_snapshot,

        unit_snapshot,

        exchange_qty,

        received_qty,

        unit_cost,

        exchange_value,

        status,

        client_id,

        client_name_snapshot,

        exchange_document_no,

        reference_no,

        note,

        created_by

      )

      values (

        v_activity.movement_id,

        v_activity.transaction_id,

        v_activity.activity_date,

        v_activity.product_code,

        v_activity.product_name,

        v_activity.unit,

        v_activity.qty,

        0,

        v_activity.unit_cost,

        v_activity.line_value,

        'PENDING',

        v_client_id,

        v_client_name,

        v_exchange_document_no,

        v_activity.reference_no,

        v_activity.note,

        auth.uid()

      )

      on conflict (
        clearance_transaction_id
      )

      do nothing;


    end loop;


  end if;



  /* =======================================================
     CLIENT BUY BACK
     CREATE RECOVERY WORK ITEM
     ======================================================= */

  if

    v_type =
      'CLIENT_BUY_BACK'

    and

    v_movement_id is not null

  then


    for v_activity in


      select

        transaction_id,

        movement_id,

        activity_date,

        product_code,

        coalesce(
          product_name_snapshot,
          product_code
        )
          as product_name,

        coalesce(
          unit_snapshot,
          ''
        )
          as unit,

        qty,

        coalesce(
          unit_cost,
          0
        )
          as unit_cost,

        coalesce(
          line_value,
          qty *
          coalesce(
            unit_cost,
            0
          )
        )
          as line_value,

        reference_no,

        note


      from
        public.stock_activity

      where

        movement_id =
          v_movement_id

        and

        upper(
          coalesce(
            movement_type,
            ''
          )
        ) =
          'DAMAGE_CLEAR'


    loop


      insert into
      public.stock_damage_recovery_items (

        clearance_movement_id,

        clearance_transaction_id,

        clearance_date,

        product_code,

        product_name_snapshot,

        unit_snapshot,

        recovery_qty,

        unit_cost,

        recovery_value,

        recovered_amount_usd,

        currency,

        status,

        client_id,

        client_name_snapshot,

        recovery_document_no,

        reference_no,

        note,

        created_by

      )

      values (

        v_activity.movement_id,

        v_activity.transaction_id,

        v_activity.activity_date,

        v_activity.product_code,

        v_activity.product_name,

        v_activity.unit,

        v_activity.qty,

        v_activity.unit_cost,

        v_activity.line_value,

        0,

        'USD',

        'PENDING',

        v_client_id,

        v_client_name,

        v_recovery_document_no,

        v_activity.reference_no,

        v_activity.note,

        auth.uid()

      )

      on conflict (
        clearance_transaction_id
      )

      do nothing;


    end loop;


  end if;



  /* =======================================================
     RESPONSE
     ======================================================= */

  return

    v_result

    ||

    jsonb_build_object(

      'clearanceType',
      v_type,

      'clearanceTypeLabel',
      v_type_label,

      'damageAuditAllocated',
      true,

      'exchangePendingCreated',
      (
        v_type =
        'EXCHANGE_FOR_GOOD_PRODUCTS'
      ),

      'recoveryPendingCreated',
      (
        v_type =
        'CLIENT_BUY_BACK'
      ),

      'clientId',
      coalesce(
        v_client_id,
        ''
      ),

      'clientName',
      coalesce(
        v_client_name,
        ''
      ),

      'exchangeDocumentNo',
      coalesce(
        v_exchange_document_no,
        ''
      ),

      'recoveryDocumentNo',
      coalesce(
        v_recovery_document_no,
        ''
      )

    );


end;

$function$
