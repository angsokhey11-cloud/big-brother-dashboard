CREATE OR REPLACE FUNCTION public.bb_stock_clear_customer_borrow(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_request_id text:=nullif(trim(coalesce(p_payload->>'requestId','')),'');
  v_borrow_id text:=trim(coalesce(p_payload->>'borrowId',''));
  v_batch_id text:=trim(coalesce(p_payload->>'batchId',''));
  v_activity_date date:=coalesce(nullif(p_payload->>'activityDate','')::date,current_date);
  v_controller_id text:=nullif(trim(coalesce(p_payload->>'inventoryControllerStaffId','')),'');
  v_controller_name text;
  v_note text:=nullif(trim(coalesce(p_payload->>'note','')),'');
  v_items jsonb:=coalesce(p_payload->'items','[]'::jsonb);
  v_existing public.stock_movement_requests%rowtype;
  v_borrow public.stock_customer_borrows%rowtype;
  v_borrow_item public.stock_customer_borrow_items%rowtype;
  v_batch public.stock_batches%rowtype;
  v_batch_item public.stock_batch_items%rowtype;
  v_product public.products%rowtype;
  v_item jsonb;
  v_qty numeric;
  v_zero numeric;
  v_purchased numeric;
  v_outstanding numeric;
  v_available numeric;
  v_clearance_id text;
  v_movement_id text;
  v_transaction_id text;
  v_total numeric:=0;
  v_response jsonb;
  v_seen text[]:=array[]::text[];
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
    v_request_id:='BORROWCLEAR-'||
      to_char(clock_timestamp() at time zone 'Asia/Phnom_Penh','YYYYMMDDHH24MISSMS')||
      '-'||substr(md5(random()::text),1,6);
  end if;

  select *
  into v_existing
  from public.stock_movement_requests
  where request_id=v_request_id;

  if found then
    return v_existing.response_payload ||
      jsonb_build_object('duplicate',true,'requestId',v_request_id);
  end if;

  if v_borrow_id='' then raise exception 'Borrow Reference is required'; end if;
  if v_batch_id='' then raise exception 'Current Open Batch is required'; end if;
  if jsonb_typeof(v_items)<>'array' or jsonb_array_length(v_items)=0 then
    raise exception 'Add at least one Product to clear';
  end if;

  select *
  into v_borrow
  from public.stock_customer_borrows
  where borrow_id=v_borrow_id
  for update;

  if not found then raise exception 'Borrow Reference % was not found',v_borrow_id; end if;
  if upper(v_borrow.status)='CLEARED' then raise exception 'Borrow % is already Cleared',v_borrow_id; end if;
  if not public.bb_has_location_access(v_borrow.location_code) then
    raise exception 'Borrow Location access denied';
  end if;

  select *
  into v_batch
  from public.stock_batches
  where batch_id=v_batch_id
  for update;

  if not found then raise exception 'Current Batch % was not found',v_batch_id; end if;
  if upper(coalesce(v_batch.status,''))<>'OPEN' then
    raise exception 'Current Batch % is not Open',v_batch_id;
  end if;
  if coalesce(v_batch.salesman_staff_id,'')<>coalesce(v_borrow.salesman_staff_id,'') then
    raise exception 'Borrow % belongs to salesman %, not Current Batch salesman %',
      v_borrow_id,coalesce(v_borrow.salesman_name_snapshot,v_borrow.salesman_staff_id),
      coalesce(v_batch.salesman_name_snapshot,v_batch.salesman_staff_id);
  end if;
  if not public.bb_has_location_access(v_batch.location_code) then
    raise exception 'Current Batch Location access denied';
  end if;

  if v_controller_id is not null then
    select s.staff_name
    into v_controller_name
    from public.staff s
    where s.staff_id=v_controller_id
      and lower(coalesce(s.status,'active'))='active';
    if not found then raise exception 'Inventory Controller was not found or inactive'; end if;
  end if;

  -- Validate before writing.
  for v_item in select value from jsonb_array_elements(v_items)
  loop
    if nullif(trim(coalesce(v_item->>'productCode','')),'') is null then
      raise exception 'Product Code is required';
    end if;
    if trim(v_item->>'productCode')=any(v_seen) then
      raise exception 'Product % was added more than once',trim(v_item->>'productCode');
    end if;
    v_seen:=array_append(v_seen,trim(v_item->>'productCode'));

    v_qty:=coalesce(nullif(v_item->>'qty','')::numeric,0);
    if v_qty<=0 then raise exception 'Clear Qty must be greater than 0'; end if;

    select *
    into v_borrow_item
    from public.stock_customer_borrow_items
    where borrow_id=v_borrow_id
      and product_code=trim(v_item->>'productCode')
    for update;

    if not found then
      raise exception 'Product % is not part of Borrow %',trim(v_item->>'productCode'),v_borrow_id;
    end if;

    v_outstanding:=greatest(v_borrow_item.borrowed_qty-v_borrow_item.cleared_qty,0);
    if v_qty>v_outstanding+0.000001 then
      raise exception '%: Clear Qty % exceeds Borrow Outstanding %',
        v_borrow_item.product_name_snapshot,v_qty,v_outstanding;
    end if;

    select *
    into v_batch_item
    from public.stock_batch_items
    where batch_id=v_batch_id
      and product_code=v_borrow_item.product_code
    for update;

    if not found then
      raise exception '% is not available in Current Batch %',
        v_borrow_item.product_name_snapshot,v_batch_id;
    end if;

    v_available:=coalesce(v_batch_item.purchased_pending_qty_snapshot,0)
                +coalesce(v_batch_item.zero_cost_pending_qty_snapshot,0);

    if v_qty>v_available+0.000001 then
      raise exception '%: Clear Qty % exceeds Current Batch available %',
        v_borrow_item.product_name_snapshot,v_qty,v_available;
    end if;
  end loop;

  v_clearance_id:=public.bb_next_prefixed_id(
    'public.stock_customer_borrow_clearances'::regclass,'clearance_id','BCL',6
  );
  v_movement_id:=public.bb_next_prefixed_id(
    'public.stock_activity'::regclass,'movement_id','STK',6
  );

  insert into public.stock_customer_borrow_clearances(
    clearance_id,request_id,borrow_id,clear_date,source_batch_id,
    inventory_controller_staff_id,inventory_controller_name_snapshot,
    note,total_qty,created_by
  ) values(
    v_clearance_id,v_request_id,v_borrow_id,v_activity_date,v_batch_id,
    v_controller_id,v_controller_name,
    v_note,1,auth.uid()
  );

  for v_item in select value from jsonb_array_elements(v_items)
  loop
    v_qty:=nullif(v_item->>'qty','')::numeric;

    select *
    into v_borrow_item
    from public.stock_customer_borrow_items
    where borrow_id=v_borrow_id
      and product_code=trim(v_item->>'productCode')
    for update;

    select *
    into v_batch_item
    from public.stock_batch_items
    where batch_id=v_batch_id
      and product_code=v_borrow_item.product_code
    for update;

    select *
    into v_product
    from public.products
    where product_code=v_borrow_item.product_code;

    -- Same simple source order used by Batch Sale: Zero-Cost first, then Purchased.
    v_zero:=least(
      v_qty,
      greatest(coalesce(v_batch_item.zero_cost_pending_qty_snapshot,0),0)
    );
    v_purchased:=greatest(v_qty-v_zero,0);

    if v_purchased>coalesce(v_batch_item.purchased_pending_qty_snapshot,0)+0.000001 then
      raise exception '%: Purchased Batch balance is insufficient',
        v_borrow_item.product_name_snapshot;
    end if;

    update public.stock_batch_items
    set
      pending_qty_snapshot=greatest(pending_qty_snapshot-v_qty,0),
      zero_cost_pending_qty_snapshot=greatest(zero_cost_pending_qty_snapshot-v_zero,0),
      purchased_pending_qty_snapshot=greatest(purchased_pending_qty_snapshot-v_purchased,0),
      other_out_qty=other_out_qty+v_qty,
      source_updated_at=now(),
      updated_at=now()
    where batch_id=v_batch_id
      and product_code=v_borrow_item.product_code;

    update public.stock_customer_borrow_items
    set cleared_qty=cleared_qty+v_qty,updated_at=now()
    where borrow_id=v_borrow_id
      and product_code=v_borrow_item.product_code;

    insert into public.stock_customer_borrow_clearance_items(
      clearance_id,product_code,qty,zero_cost_qty,purchased_qty
    ) values(
      v_clearance_id,v_borrow_item.product_code,v_qty,v_zero,v_purchased
    );

    if v_zero>0 then
      v_transaction_id:=public.bb_next_prefixed_id(
        'public.stock_activity'::regclass,'transaction_id','TRX',6
      );
      insert into public.stock_activity(
        transaction_id,batch_id,activity_date,activity_type,
        product_code,product_name_snapshot,qty,unit_snapshot,
        location_code,from_location_code,
        inventory_controller_staff_id,inventory_controller_name_snapshot,
        salesman_staff_id,salesman_name_snapshot,
        reference_no,note,source_created_at,movement_id,flow,movement_type,
        from_bucket,to_bucket,source_entity_type,source_id,source_name,
        customer_id,customer_name_snapshot,
        unit_cost,line_value,location_name_snapshot,client_request_id
      ) values(
        v_transaction_id,v_batch_id,v_activity_date,'Clear Borrowed Stock',
        v_borrow_item.product_code,v_borrow_item.product_name_snapshot,v_zero,
        coalesce(v_borrow_item.unit_snapshot,v_product.unit,''),
        v_batch.location_code,v_batch.location_code,
        v_controller_id,v_controller_name,
        v_batch.salesman_staff_id,v_batch.salesman_name_snapshot,
        v_clearance_id,v_note,now(),v_movement_id,'OUTFLOW','CUSTOMER_BORROW_CLEAR',
        'BATCH_ZERO_COST','CUSTOMER_BORROW_RETURN',
        'CUSTOMER_BORROW',v_borrow_id,v_borrow.customer_name_snapshot,
        v_borrow.customer_id,v_borrow.customer_name_snapshot,
        0,0,coalesce(v_batch.location_name_snapshot,v_batch.location_code),v_request_id
      );
    end if;

    if v_purchased>0 then
      v_transaction_id:=public.bb_next_prefixed_id(
        'public.stock_activity'::regclass,'transaction_id','TRX',6
      );
      insert into public.stock_activity(
        transaction_id,batch_id,activity_date,activity_type,
        product_code,product_name_snapshot,qty,unit_snapshot,
        location_code,from_location_code,
        inventory_controller_staff_id,inventory_controller_name_snapshot,
        salesman_staff_id,salesman_name_snapshot,
        reference_no,note,source_created_at,movement_id,flow,movement_type,
        from_bucket,to_bucket,source_entity_type,source_id,source_name,
        customer_id,customer_name_snapshot,
        unit_cost,line_value,location_name_snapshot,client_request_id
      ) values(
        v_transaction_id,v_batch_id,v_activity_date,'Clear Borrowed Stock',
        v_borrow_item.product_code,v_borrow_item.product_name_snapshot,v_purchased,
        coalesce(v_borrow_item.unit_snapshot,v_product.unit,''),
        v_batch.location_code,v_batch.location_code,
        v_controller_id,v_controller_name,
        v_batch.salesman_staff_id,v_batch.salesman_name_snapshot,
        v_clearance_id,v_note,now(),v_movement_id,'OUTFLOW','CUSTOMER_BORROW_CLEAR',
        'BATCH_PENDING','CUSTOMER_BORROW_RETURN',
        'CUSTOMER_BORROW',v_borrow_id,v_borrow.customer_name_snapshot,
        v_borrow.customer_id,v_borrow.customer_name_snapshot,
        0,0,coalesce(v_batch.location_name_snapshot,v_batch.location_code),v_request_id
      );
    end if;

    v_total:=v_total+v_qty;
  end loop;

  update public.stock_customer_borrow_clearances
  set total_qty=v_total
  where clearance_id=v_clearance_id;

  update public.stock_customer_borrows b
  set
    total_cleared_qty=coalesce((
      select sum(i.cleared_qty)
      from public.stock_customer_borrow_items i
      where i.borrow_id=b.borrow_id
    ),0),
    status=case
      when coalesce((
        select sum(i.borrowed_qty-i.cleared_qty)
        from public.stock_customer_borrow_items i
        where i.borrow_id=b.borrow_id
      ),0)<=0.000001 then 'CLEARED'
      else 'PARTIAL'
    end,
    updated_at=now()
  where b.borrow_id=v_borrow_id;

  perform public.bb_stock_refresh_batch_status_internal(v_batch_id);
  perform public.bb_stock_touch_revision_internal();

  v_response:=jsonb_build_object(
    'success',true,
    'version','CUSTOMER-BORROW-V1',
    'movementType','CUSTOMER_BORROW_CLEAR',
    'movementId',v_movement_id,
    'clearanceId',v_clearance_id,
    'borrowId',v_borrow_id,
    'batchId',v_batch_id,
    'totalQty',v_total,
    'requestId',v_request_id,
    'borrowStatus',(select status from public.stock_customer_borrows where borrow_id=v_borrow_id)
  );

  insert into public.stock_movement_requests(
    request_id,movement_id,response_payload,created_by
  ) values(
    v_request_id,v_movement_id,v_response,auth.uid()
  );

  return v_response;
end;
$function$
