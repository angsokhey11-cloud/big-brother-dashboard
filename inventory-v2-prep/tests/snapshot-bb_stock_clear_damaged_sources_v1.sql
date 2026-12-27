CREATE OR REPLACE FUNCTION public.bb_stock_clear_damaged_sources_v1(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_request_id text:=nullif(trim(coalesce(p_payload->>'requestId','')),'');
  v_existing public.stock_movement_requests%rowtype;
  v_activity_date date:=coalesce(nullif(p_payload->>'activityDate','')::date,current_date);
  v_location_code text:=coalesce(
    nullif(trim(coalesce(p_payload->>'locationCode','')),''),
    nullif(trim(coalesce(p_payload->>'warehouseLocationCode','')),''),
    public.bb_stock_default_warehouse_internal()
  );
  v_location_name text;
  v_controller_id text:=nullif(trim(coalesce(p_payload->>'inventoryControllerStaffId','')),'');
  v_controller_name text;
  v_reference_no text:=nullif(trim(coalesce(p_payload->>'referenceNo','')),'');
  v_note text:=nullif(trim(coalesce(p_payload->>'note','')),'');
  v_items jsonb:=coalesce(p_payload->'items','[]'::jsonb);
  v_item jsonb;
  v_product public.products%rowtype;
  v_qty numeric;
  v_p_qty numeric;
  v_z_qty numeric;
  v_source text;
  v_available numeric;
  v_cost numeric;
  v_value numeric;
  v_movement_id text;
  v_transaction_id text;
  v_revision text;
  v_lines jsonb:='[]'::jsonb;
  v_deltas jsonb:='[]'::jsonb;
  v_response jsonb;
  v_seen text[]:=array[]::text[];
  v_total_qty numeric:=0;
  v_total_value numeric:=0;
begin
  if not public.bb_is_active_user()
     or not public.bb_stock_keyin_route_access('create') then
    raise exception 'Stock Management create access denied';
  end if;
  if not public.bb_stock_ready_internal() then
    raise exception 'Stock Supabase cutover is not ready yet';
  end if;

  perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));

  if v_request_id is null then
    v_request_id:='STKREQ-'||
      to_char(clock_timestamp() at time zone 'Asia/Phnom_Penh','YYYYMMDDHH24MISSMS')||'-'||
      substr(md5(random()::text),1,6);
  end if;

  select * into v_existing
  from public.stock_movement_requests
  where request_id=v_request_id;
  if found then
    return v_existing.response_payload||jsonb_build_object('duplicate',true,'requestId',v_request_id);
  end if;

  if not exists(
    select 1 from public.locations
    where location_code=v_location_code and active=true
  ) then
    raise exception 'Stock Location % is not active',v_location_code;
  end if;
  if not public.bb_has_location_access(v_location_code) then
    raise exception 'Stock Location access denied';
  end if;
  select location_name into v_location_name
  from public.locations
  where location_code=v_location_code;

  if v_controller_id is not null then
    select staff_name into v_controller_name
    from public.staff
    where staff_id=v_controller_id
      and lower(coalesce(status,'active'))='active';
    if not found then
      raise exception 'Inventory Controller was not found or is inactive';
    end if;
  end if;

  if jsonb_typeof(v_items)<>'array' or jsonb_array_length(v_items)=0 then
    raise exception 'Add at least one damaged Product';
  end if;

  for v_item in select value from jsonb_array_elements(v_items)
  loop
    if nullif(trim(coalesce(v_item->>'productCode','')),'') is null then
      raise exception 'Product Code is required';
    end if;
    if trim(v_item->>'productCode')=any(v_seen) then
      raise exception 'Product % was added more than once',v_item->>'productCode';
    end if;
    v_seen:=array_append(v_seen,trim(v_item->>'productCode'));

    select * into v_product
    from public.products
    where product_code=trim(v_item->>'productCode') and active=true;
    if not found then
      raise exception 'Product % was not found or is inactive',v_item->>'productCode';
    end if;

    v_qty:=coalesce(nullif(v_item->>'qty','')::numeric,0);
    if v_qty<=0 then
      raise exception '%: Qty must be greater than 0',v_product.product_name;
    end if;

    IF NOT (v_item ? 'purchasedQty' AND v_item ? 'zeroCostQty') THEN
      RAISE EXCEPTION 'Purchased and Zero-Cost damage quantities are required';
    END IF;
    v_p_qty:=coalesce(nullif(v_item->>'purchasedQty','')::numeric,0);
    v_z_qty:=coalesce(nullif(v_item->>'zeroCostQty','')::numeric,0);
    IF v_p_qty<0 OR v_z_qty<0 OR abs(v_qty-v_p_qty-v_z_qty)>0.000001 THEN
      RAISE EXCEPTION 'Purchased plus Zero-Cost damage must equal the requested quantity';
    END IF;
    IF v_p_qty>public.bb_stock_damaged_source_available_v1(v_product.product_code,'PURCHASED')+0.000001
      OR v_z_qty>public.bb_stock_damaged_source_available_v1(v_product.product_code,'ZERO_COST')+0.000001 THEN
      RAISE EXCEPTION 'Insufficient damaged stock by source: %',v_product.product_name;
    END IF;
    select coalesce(b.damaged,0) into v_available
    from public.bb_stock_balance_internal() b
    where b.product_code=v_product.product_code;
    v_available:=coalesce(v_available,0);

    if v_qty>v_available+0.000001 then
      raise exception '%: Qty % is greater than Damaged Stock %',v_product.product_name,v_qty,v_available;
    end if;
  end loop;

  v_movement_id:=public.bb_next_prefixed_id(
    'public.stock_activity'::regclass,'movement_id','STK',6
  );

  for v_item in select value from jsonb_array_elements(v_items)
  loop
    select * into v_product
    from public.products
    where product_code=trim(v_item->>'productCode');

    v_p_qty:=coalesce(nullif(v_item->>'purchasedQty','')::numeric,0);
    v_z_qty:=coalesce(nullif(v_item->>'zeroCostQty','')::numeric,0);
    FOR v_source IN SELECT unnest(ARRAY['PURCHASED','ZERO_COST']) LOOP
    v_qty:=CASE WHEN v_source='PURCHASED' THEN v_p_qty ELSE v_z_qty END;
    IF v_qty<=0 THEN CONTINUE; END IF;
    v_cost:=CASE WHEN v_source='ZERO_COST' THEN 0
     ELSE coalesce(public.bb_stock_average_cost_internal(v_product.product_code),0) END;
    v_value:=round(v_qty*v_cost,2);
    v_total_qty:=v_total_qty+v_qty;
    v_total_value:=v_total_value+v_value;

    v_transaction_id:=public.bb_next_prefixed_id(
      'public.stock_activity'::regclass,'transaction_id','TRX',6
    );

    insert into public.stock_activity(
      transaction_id,activity_date,activity_type,
      product_code,product_name_snapshot,qty,unit_snapshot,
      location_code,from_location_code,to_location_code,
      inventory_controller_staff_id,inventory_controller_name_snapshot,
      reference_no,note,source_created_at,
      movement_id,flow,movement_type,from_bucket,to_bucket,
      source_entity_type,source_id,source_name,
      damage_source,unit_cost,line_value,location_name_snapshot,
      client_request_id
    ) values (
      v_transaction_id,v_activity_date,'Damaged Stock Cleared',
      v_product.product_code,v_product.product_name,v_qty,coalesce(v_product.unit,''),
      v_location_code,v_location_code,null,
      v_controller_id,v_controller_name,
      v_reference_no,v_note,now(),
      v_movement_id,'OUTFLOW','DAMAGE_CLEAR','DAMAGED','CLEARED',
      'BB_DAMAGE_CLEAR_SOURCE',v_source,v_product.product_name,
      'CLEARANCE',v_cost,v_value,coalesce(v_location_name,v_location_code),
      v_request_id
    );

    v_lines:=v_lines||jsonb_build_array(jsonb_build_object(
      'transactionId',v_transaction_id,
      'productCode',v_product.product_code,
      'productName',v_product.product_name,
      'qty',v_qty,
      'unit',coalesce(v_product.unit,''),
      'damagedSource',v_source,
      'unitCost',round(v_cost,6),
      'lineValue',v_value,
      'fromBucket','DAMAGED',
      'toBucket','CLEARED'
    ));

    v_deltas:=v_deltas||jsonb_build_array(jsonb_build_object(
      'productCode',v_product.product_code,
      'productName',v_product.product_name,
      'warehouseDelta',0,
      'batchPendingDelta',0,
      'totalGoodDelta',0,
      'damagedDelta',-v_qty
    ));
    END LOOP; /* BB_DAMAGE_CLEAR_SEPARATE_SOURCE_V1 */
  end loop;

  v_revision:=public.bb_stock_touch_revision_internal();

  v_response:=jsonb_build_object(
    'success',true,
    'version','DAMAGED-STOCK-V1',
    'revision',v_revision,
    'requestId',v_request_id,
    'movementId',v_movement_id,
    'flow','OUTFLOW',
    'movementType','DAMAGE_CLEAR',
    'activityDate',v_activity_date::text,
    'locationCode',v_location_code,
    'locationName',coalesce(v_location_name,v_location_code),
    'totalQty',round(v_total_qty,6),
    'totalValue',round(v_total_value,2),
    'lines',v_lines,
    'deltas',v_deltas,
    'message','Damaged Stock cleared successfully.'
  );

  insert into public.stock_movement_requests(
    request_id,movement_id,response_payload,created_by
  ) values (
    v_request_id,v_movement_id,v_response,auth.uid()
  );

  return v_response;
end;
$function$
