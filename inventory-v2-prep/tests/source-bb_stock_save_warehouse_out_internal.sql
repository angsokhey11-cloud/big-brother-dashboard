CREATE OR REPLACE FUNCTION public.bb_stock_save_warehouse_out_internal(p_payload jsonb, p_type text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_request_id text := nullif(trim(coalesce(p_payload->>'requestId','')),'');
  v_existing public.stock_movement_requests%rowtype;

  v_activity_date date :=
    coalesce(nullif(p_payload->>'activityDate','')::date,current_date);

  v_location_code text :=
    coalesce(
      nullif(trim(coalesce(p_payload->>'warehouseLocationCode','')),''),
      nullif(trim(coalesce(p_payload->>'locationCode','')),''),
      public.bb_stock_default_warehouse_internal()
    );

  v_location_name text;

  v_controller_id text :=
    nullif(trim(coalesce(p_payload->>'inventoryControllerStaffId','')),'');
  v_controller_name text;

  v_staff_id text :=
    nullif(trim(coalesce(p_payload->>'staffId','')),'');
  v_staff_name text;

  v_reference_no text :=
    nullif(trim(coalesce(p_payload->>'referenceNo','')),'');
  v_note text :=
    nullif(trim(coalesce(p_payload->>'note','')),'');

  v_items jsonb := coalesce(p_payload->'items','[]'::jsonb);
  v_item jsonb;
  v_product public.products%rowtype;

  v_requested_qty numeric;
  v_purchased_qty numeric;
  v_zero_cost_qty numeric;
  v_total_qty numeric;
  v_purchased_available numeric;
  v_zero_cost_available numeric;
  v_available numeric;
  v_has_explicit_split boolean;

  v_purchase_cost numeric;
  v_line_value numeric;

  v_movement_id text;
  v_transaction_id text;
  v_purchased_transaction_id text;
  v_zero_transaction_id text;

  v_revision text;
  v_lines jsonb := '[]'::jsonb;
  v_deltas jsonb := '[]'::jsonb;
  v_response jsonb;
  v_seen text[] := array[]::text[];

  v_expense_total numeric := 0;
  v_expense_id text;
  v_expense_category_id text;
begin
  perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));

  p_type := upper(trim(p_type));

  if p_type not in ('STOCK_DAMAGE','STAFF_ALLOWANCE') then
    raise exception 'Invalid warehouse outflow type';
  end if;

  if p_type='STOCK_DAMAGE'
     and upper(trim(coalesce(p_payload->>'damageSource','WAREHOUSE'))) <> 'WAREHOUSE'
  then
    raise exception 'This function handles Warehouse Damage only';
  end if;

  if v_request_id is null then
    v_request_id :=
      'STKREQ-'
      ||to_char(
          clock_timestamp() at time zone 'Asia/Phnom_Penh',
          'YYYYMMDDHH24MISSMS'
        )
      ||'-'
      ||substr(md5(random()::text),1,6);
  end if;

  select *
    into v_existing
  from public.stock_movement_requests
  where request_id=v_request_id;

  if found then
    return
      v_existing.response_payload
      ||jsonb_build_object(
          'duplicate',true,
          'requestId',v_request_id
        );
  end if;

  if not exists(
    select 1
    from public.locations
    where location_code=v_location_code
      and active=true
  ) then
    raise exception 'Warehouse Location % is not active',v_location_code;
  end if;

  if not public.bb_has_location_access(v_location_code) then
    raise exception 'Stock Location access denied';
  end if;

  select location_name
    into v_location_name
  from public.locations
  where location_code=v_location_code;

  if v_controller_id is not null then
    select staff_name
      into v_controller_name
    from public.staff
    where staff_id=v_controller_id
      and lower(coalesce(status,'active'))='active';

    if not found then
      raise exception 'Inventory Controller was not found or is inactive';
    end if;
  end if;

  if p_type='STAFF_ALLOWANCE' then
    if v_staff_id is null then
      raise exception 'Staff is required for Stock Allowance';
    end if;

    select staff_name
      into v_staff_name
    from public.staff
    where staff_id=v_staff_id
      and lower(coalesce(status,'active'))='active';

    if not found then
      raise exception 'Staff was not found or is inactive';
    end if;

    select expense_category_id
      into v_expense_category_id
    from public.expense_categories
    where lower(trim(category_name))='staff allowance'
      and expense_type='OPERATING EXPENSE'
      and active=true
    limit 1;

    if v_expense_category_id is null then
      raise exception 'Staff Allowance expense category is missing or inactive';
    end if;
  end if;

  if jsonb_typeof(v_items)<>'array'
     or jsonb_array_length(v_items)=0
  then
    raise exception 'Add at least one Product';
  end if;

  /* Validate all lines before writing. */
  for v_item in
    select value
    from jsonb_array_elements(v_items)
  loop
    if nullif(trim(coalesce(v_item->>'productCode','')),'') is null then
      raise exception 'Product Code is required';
    end if;

    if trim(v_item->>'productCode')=any(v_seen) then
      raise exception 'Product % was added more than once',v_item->>'productCode';
    end if;

    v_seen:=array_append(v_seen,trim(v_item->>'productCode'));

    select *
      into v_product
    from public.products
    where product_code=trim(v_item->>'productCode')
      and active=true;

    if not found then
      raise exception 'Product % was not found or is inactive',v_item->>'productCode';
    end if;

    if p_type='STAFF_ALLOWANCE' then
      v_purchased_available :=
        greatest(
          public.bb_stock_warehouse_purchased_qty_internal(v_product.product_code),
          0
        );

      v_zero_cost_available :=
        greatest(
          public.bb_stock_warehouse_zero_cost_qty_internal(v_product.product_code),
          0
        );

      v_has_explicit_split :=
        (v_item ? 'purchasedQty')
        or (v_item ? 'purchaseQty')
        or (v_item ? 'zeroCostQty');

      if v_has_explicit_split then
        v_purchased_qty :=
          greatest(
            coalesce(
              nullif(v_item->>'purchasedQty','')::numeric,
              nullif(v_item->>'purchaseQty','')::numeric,
              0
            ),
            0
          );

        v_zero_cost_qty :=
          greatest(
            coalesce(
              nullif(v_item->>'zeroCostQty','')::numeric,
              0
            ),
            0
          );
      else
        v_requested_qty :=
          coalesce(nullif(v_item->>'qty','')::numeric,0);

        if v_requested_qty<=0 then
          raise exception '%: Qty must be greater than 0',v_product.product_name;
        end if;

        /* Staff Allowance consumes Zero-Cost Warehouse first. */
        v_zero_cost_qty :=
          least(v_requested_qty,v_zero_cost_available);

        v_purchased_qty :=
          greatest(v_requested_qty-v_zero_cost_qty,0);
      end if;

      v_total_qty:=v_purchased_qty+v_zero_cost_qty;

      if v_total_qty<=0 then
        raise exception '%: Qty must be greater than 0',v_product.product_name;
      end if;

      v_available:=v_purchased_available+v_zero_cost_available;

      if v_total_qty>v_available+0.000001 then
        raise exception
          '%: Qty % is greater than Warehouse Stock %',
          v_product.product_name,
          v_total_qty,
          v_available;
      end if;

      if v_purchased_qty>v_purchased_available+0.000001 then
        raise exception
          '%: Purchased Qty % is greater than Purchased Warehouse Stock %',
          v_product.product_name,
          v_purchased_qty,
          v_purchased_available;
      end if;

      if v_zero_cost_qty>v_zero_cost_available+0.000001 then
        raise exception
          '%: Zero-Cost Qty % is greater than Zero-Cost Warehouse Stock %',
          v_product.product_name,
          v_zero_cost_qty,
          v_zero_cost_available;
      end if;
    else
      v_requested_qty:=coalesce(nullif(v_item->>'qty','')::numeric,0);

      if v_requested_qty<=0 then
        raise exception '%: Qty must be greater than 0',v_product.product_name;
      end if;

      v_available:=
        public.bb_stock_warehouse_purchased_qty_internal(v_product.product_code);

      if v_requested_qty>v_available+0.000001 then
        raise exception
          '%: Qty % is greater than Warehouse Good %',
          v_product.product_name,
          v_requested_qty,
          v_available;
      end if;
    end if;
  end loop;

  v_movement_id :=
    public.bb_next_prefixed_id(
      'public.stock_activity'::regclass,
      'movement_id',
      'STK',
      6
    );

  for v_item in
    select value
    from jsonb_array_elements(v_items)
  loop
    select *
      into v_product
    from public.products
    where product_code=trim(v_item->>'productCode');

    v_purchased_transaction_id:=null;
    v_zero_transaction_id:=null;

    if p_type='STAFF_ALLOWANCE' then
      v_purchased_available :=
        greatest(
          public.bb_stock_warehouse_purchased_qty_internal(v_product.product_code),
          0
        );

      v_zero_cost_available :=
        greatest(
          public.bb_stock_warehouse_zero_cost_qty_internal(v_product.product_code),
          0
        );

      v_has_explicit_split :=
        (v_item ? 'purchasedQty')
        or (v_item ? 'purchaseQty')
        or (v_item ? 'zeroCostQty');

      if v_has_explicit_split then
        v_purchased_qty :=
          greatest(
            coalesce(
              nullif(v_item->>'purchasedQty','')::numeric,
              nullif(v_item->>'purchaseQty','')::numeric,
              0
            ),
            0
          );

        v_zero_cost_qty :=
          greatest(
            coalesce(
              nullif(v_item->>'zeroCostQty','')::numeric,
              0
            ),
            0
          );
      else
        v_requested_qty :=
          coalesce(nullif(v_item->>'qty','')::numeric,0);

        v_zero_cost_qty :=
          least(v_requested_qty,v_zero_cost_available);

        v_purchased_qty :=
          greatest(v_requested_qty-v_zero_cost_qty,0);
      end if;

      v_total_qty:=v_purchased_qty+v_zero_cost_qty;

      /* Purchased allowance: carry current purchased inventory cost. */
      if v_purchased_qty>0 then
        v_purchase_cost :=
          public.bb_stock_average_cost_internal(v_product.product_code);

        if coalesce(v_purchase_cost,0)<=0 then
          raise exception
            '%: Purchased stock cost is missing; Staff Allowance was not saved',
            v_product.product_name;
        end if;

        v_line_value :=
          round(v_purchased_qty*v_purchase_cost,6);

        v_transaction_id :=
          public.bb_next_prefixed_id(
            'public.stock_activity'::regclass,
            'transaction_id',
            'TRX',
            6
          );

        v_purchased_transaction_id:=v_transaction_id;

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
          staff_id,
          staff_name_snapshot,
          unit_cost,
          line_value,
          location_name_snapshot,
          client_request_id
        )
        values(
          v_transaction_id,
          v_activity_date,
          'Stock Out',
          v_product.product_code,
          v_product.product_name,
          v_purchased_qty,
          coalesce(v_product.unit,''),
          v_location_code,
          v_location_code,
          v_controller_id,
          v_controller_name,
          v_reference_no,
          v_note,
          now(),
          v_movement_id,
          'OUTFLOW',
          'STAFF_ALLOWANCE',
          'WAREHOUSE_GOOD',
          'EXTERNAL',
          'STAFF',
          v_staff_id,
          v_staff_name,
          v_staff_id,
          v_staff_name,
          v_purchase_cost,
          v_line_value,
          coalesce(v_location_name,v_location_code),
          v_request_id
        );

        v_expense_total:=v_expense_total+v_line_value;
      end if;

      /* Zero-Cost allowance: reduce stock only, never create expense value. */
      if v_zero_cost_qty>0 then
        v_transaction_id :=
          public.bb_next_prefixed_id(
            'public.stock_activity'::regclass,
            'transaction_id',
            'TRX',
            6
          );

        v_zero_transaction_id:=v_transaction_id;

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
          staff_id,
          staff_name_snapshot,
          unit_cost,
          line_value,
          location_name_snapshot,
          client_request_id
        )
        values(
          v_transaction_id,
          v_activity_date,
          'Stock Out',
          v_product.product_code,
          v_product.product_name,
          v_zero_cost_qty,
          coalesce(v_product.unit,''),
          v_location_code,
          v_location_code,
          v_controller_id,
          v_controller_name,
          v_reference_no,
          v_note,
          now(),
          v_movement_id,
          'OUTFLOW',
          'STAFF_ALLOWANCE',
          'WAREHOUSE_ZERO_COST',
          'EXTERNAL',
          'STAFF',
          v_staff_id,
          v_staff_name,
          v_staff_id,
          v_staff_name,
          0,
          0,
          coalesce(v_location_name,v_location_code),
          v_request_id
        );
      end if;

      v_lines :=
        v_lines
        ||jsonb_build_array(
            jsonb_build_object(
              'productCode',v_product.product_code,
              'productName',v_product.product_name,
              'unit',coalesce(v_product.unit,''),
              'qty',v_total_qty,
              'purchasedQty',v_purchased_qty,
              'zeroCostQty',v_zero_cost_qty,
              'purchasedUnitCost',case when v_purchased_qty>0 then v_purchase_cost else 0 end,
              'purchasedValueUSD',case when v_purchased_qty>0 then v_line_value else 0 end,
              'purchasedTransactionId',coalesce(v_purchased_transaction_id,''),
              'zeroCostTransactionId',coalesce(v_zero_transaction_id,'')
            )
          );

      v_deltas :=
        v_deltas
        ||jsonb_build_array(
            jsonb_build_object(
              'productCode',v_product.product_code,
              'productName',v_product.product_name,
              'warehouseDelta',-v_total_qty,
              'warehousePurchasedDelta',-v_purchased_qty,
              'warehouseZeroCostDelta',-v_zero_cost_qty,
              'batchPendingDelta',0,
              'batchPurchasedDelta',0,
              'batchZeroCostDelta',0,
              'totalGoodDelta',-v_total_qty,
              'damagedDelta',0
            )
          );
    else
      /* Preserve existing Warehouse Damage behavior. */
      v_requested_qty:=nullif(v_item->>'qty','')::numeric;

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
        damage_source,
        location_name_snapshot,
        client_request_id
      )
      values(
        v_transaction_id,
        v_activity_date,
        'Damaged Stock',
        v_product.product_code,
        v_product.product_name,
        v_requested_qty,
        coalesce(v_product.unit,''),
        v_location_code,
        v_location_code,
        v_controller_id,
        v_controller_name,
        v_reference_no,
        v_note,
        now(),
        v_movement_id,
        'OUTFLOW',
        'STOCK_DAMAGE',
        'WAREHOUSE_GOOD',
        'DAMAGED',
        'WAREHOUSE',
        coalesce(v_location_name,v_location_code),
        v_request_id
      );

      v_lines :=
        v_lines
        ||jsonb_build_array(
            jsonb_build_object(
              'transactionId',v_transaction_id,
              'productCode',v_product.product_code,
              'productName',v_product.product_name,
              'qty',v_requested_qty,
              'unit',coalesce(v_product.unit,''),
              'fromBucket','WAREHOUSE_GOOD',
              'toBucket','DAMAGED'
            )
          );

      v_deltas :=
        v_deltas
        ||jsonb_build_array(
            jsonb_build_object(
              'productCode',v_product.product_code,
              'productName',v_product.product_name,
              'warehouseDelta',-v_requested_qty,
              'batchPendingDelta',0,
              'totalGoodDelta',-v_requested_qty,
              'damagedDelta',v_requested_qty
            )
          );
    end if;
  end loop;

  if p_type='STAFF_ALLOWANCE'
     and v_expense_total>0.000001
  then
    v_expense_total:=round(v_expense_total,2);

    if not exists(
      select 1
      from public.expenses
      where reference_no=v_movement_id
        and lower(trim(coalesce(category_name_snapshot,'')))='staff allowance'
    ) then
      v_expense_id :=
        public.bb_next_prefixed_id(
          'public.expenses'::regclass,
          'expense_id',
          'EXP',
          6
        );

      insert into public.expenses(
        expense_id,
        expense_date,
        expense_type,
        expense_category_id,
        category_name_snapshot,
        payee_id,
        payee_name_snapshot,
        description,
        currency,
        exchange_rate,
        amount,
        amount_usd,
        payment_method,
        reference_no,
        due_date,
        status,
        paid_amount,
        balance,
        note,
        source_created_at,
        source_updated_at
      )
      values(
        v_expense_id,
        v_activity_date,
        'OPERATING EXPENSE',
        v_expense_category_id,
        'Staff Allowance',
        null,
        v_staff_name,
        'Stock allowance to '||v_staff_name,
        'USD',
        1,
        v_expense_total,
        v_expense_total,
        'Inventory',
        v_movement_id,
        null,
        'PAID',
        v_expense_total,
        0,
        'Auto-created from Stock Staff Allowance. Purchased stock only; Zero-Cost stock excluded.',
        now(),
        now()
      );
    else
      select expense_id
        into v_expense_id
      from public.expenses
      where reference_no=v_movement_id
        and lower(trim(coalesce(category_name_snapshot,'')))='staff allowance'
      order by created_at
      limit 1;
    end if;
  end if;

  v_revision:=public.bb_stock_touch_revision_internal();

  v_response :=
    jsonb_build_object(
      'success',true,
      'version',case when p_type='STAFF_ALLOWANCE'
                     then 'STAFF-ALLOWANCE-EXPENSE-V1'
                     else 'SUPABASE-STOCK-V1'
                end,
      'revision',v_revision,
      'requestId',v_request_id,
      'movementId',v_movement_id,
      'batchId','',
      'flow','OUTFLOW',
      'movementType',p_type,
      'damageSource',case when p_type='STOCK_DAMAGE' then 'WAREHOUSE' else '' end,
      'activityDate',v_activity_date::text,
      'inventoryAllocationRule',case when p_type='STAFF_ALLOWANCE'
                                     then 'ZERO_COST_FIRST_THEN_PURCHASED'
                                     else ''
                                end,
      'staffAllowanceExpenseUSD',case when p_type='STAFF_ALLOWANCE'
                                      then round(v_expense_total,2)
                                      else 0
                                 end,
      'expenseId',coalesce(v_expense_id,''),
      'lines',v_lines,
      'deltas',v_deltas,
      'message',case
                  when p_type='STOCK_DAMAGE'
                    then 'Warehouse Damage saved successfully.'
                  when v_expense_total>0.000001
                    then 'Staff Allowance saved. Purchased stock cost was recorded as Staff Allowance Expense.'
                  else 'Staff Allowance saved from Zero-Cost stock. No expense was recorded.'
                end
    );

  insert into public.stock_movement_requests(
    request_id,
    movement_id,
    response_payload,
    created_by
  )
  values(
    v_request_id,
    v_movement_id,
    v_response,
    auth.uid()
  );

  return v_response;
end;
$function$
