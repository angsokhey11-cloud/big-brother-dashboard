CREATE OR REPLACE FUNCTION public.bb_stock_save_customer_borrow(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_request_id text:=nullif(trim(coalesce(p_payload->>'requestId','')),'');
  v_borrow_date date:=coalesce(nullif(p_payload->>'borrowDate','')::date,nullif(p_payload->>'activityDate','')::date,current_date);
  v_batch_id text:=trim(coalesce(p_payload->>'batchId',''));
  v_customer_id text:=trim(coalesce(p_payload->>'customerId',''));
  v_manual_customer_name text:=nullif(trim(coalesce(p_payload->>'manualCustomerName','')),'' );
  v_customer_name text;
  v_activity_date date:=coalesce(nullif(p_payload->>'activityDate','')::date,current_date);
  v_controller_id text:=nullif(trim(coalesce(p_payload->>'inventoryControllerStaffId','')),'');
  v_controller_name text;
  v_note text:=nullif(trim(coalesce(p_payload->>'note','')),'');
  v_items jsonb:=coalesce(p_payload->'items','[]'::jsonb);
  v_existing public.stock_movement_requests%rowtype;
  v_batch public.stock_batches%rowtype;
  v_customer public.customers%rowtype;
  v_product public.products%rowtype;
  v_item jsonb;
  v_qty numeric;
  v_cost numeric;
  v_borrow_id text;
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
    v_request_id:='BORROW-'||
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

  if v_batch_id='' then raise exception 'Open Batch is required'; end if;
  if v_customer_id='' and v_manual_customer_name is null then raise exception 'Borrow From Customer or Manual Customer Name is required'; end if;
  if jsonb_typeof(v_items)<>'array' or jsonb_array_length(v_items)=0 then
    raise exception 'Add at least one Product';
  end if;

  select *
  into v_batch
  from public.stock_batches
  where batch_id=v_batch_id
  for update;

  if not found then raise exception 'Batch % was not found',v_batch_id; end if;
  if upper(coalesce(v_batch.status,''))<>'OPEN' then
    raise exception 'Batch % is not Open',v_batch_id;
  end if;
  if not public.bb_has_location_access(v_batch.location_code) then
    raise exception 'Batch Location access denied';
  end if;

  if v_customer_id<>'' then
    select *
    into v_customer
    from public.customers
    where customer_id=v_customer_id
      and coalesce(active,true)=true;

    if not found then raise exception 'Customer % was not found or inactive',v_customer_id; end if;
    v_customer_name:=coalesce(v_manual_customer_name,v_customer.customer_name);
  else
    v_customer_name:=v_manual_customer_name;
  end if;

  if v_controller_id is not null then
    select s.staff_name
    into v_controller_name
    from public.staff s
    where s.staff_id=v_controller_id
      and lower(coalesce(s.status,'active'))='active';
    if not found then raise exception 'Inventory Controller was not found or inactive'; end if;
  end if;

  -- Validate every line before writing anything.
  for v_item in select value from jsonb_array_elements(v_items)
  loop
    if nullif(trim(coalesce(v_item->>'productCode','')),'') is null then
      raise exception 'Product Code is required';
    end if;

    if trim(v_item->>'productCode')=any(v_seen) then
      raise exception 'Product % was added more than once',trim(v_item->>'productCode');
    end if;
    v_seen:=array_append(v_seen,trim(v_item->>'productCode'));

    select *
    into v_product
    from public.products
    where product_code=trim(v_item->>'productCode')
      and coalesce(active,true)=true;

    if not found then
      raise exception 'Product % was not found or inactive',trim(v_item->>'productCode');
    end if;

    v_qty:=coalesce(nullif(v_item->>'qty','')::numeric,0);
    if v_qty<=0 then raise exception '%: Qty must be greater than 0',v_product.product_name; end if;

    v_cost:=public.bb_stock_borrow_cost_basis_internal(v_product.product_code);
    if v_cost<=0 then
      raise exception '%: no valid Purchased cost exists yet. Record a real Purchase cost before borrowing this Product.',
        v_product.product_name;
    end if;
  end loop;

  v_borrow_id:=public.bb_next_prefixed_id(
    'public.stock_customer_borrows'::regclass,'borrow_id','BOR',6
  );
  v_movement_id:=public.bb_next_prefixed_id(
    'public.stock_activity'::regclass,'movement_id','STK',6
  );

  insert into public.stock_customer_borrows(
    borrow_id,request_id,borrow_date,original_batch_id,
    salesman_staff_id,salesman_name_snapshot,
    customer_id,customer_name_snapshot,
    location_code,location_name_snapshot,
    inventory_controller_staff_id,inventory_controller_name_snapshot,
    note,status,created_by
  ) values(
    v_borrow_id,v_request_id,v_borrow_date,v_batch.batch_id,
    v_batch.salesman_staff_id,v_batch.salesman_name_snapshot,
    nullif(v_customer_id,''),v_customer_name,
    v_batch.location_code,v_batch.location_name_snapshot,
    v_controller_id,v_controller_name,
    v_note,'OPEN',auth.uid()
  );

  for v_item in select value from jsonb_array_elements(v_items)
  loop
    select *
    into v_product
    from public.products
    where product_code=trim(v_item->>'productCode');

    v_qty:=nullif(v_item->>'qty','')::numeric;
    v_cost:=public.bb_stock_borrow_cost_basis_internal(v_product.product_code);
    v_total:=v_total+v_qty;

    insert into public.stock_customer_borrow_items(
      borrow_id,product_code,product_name_snapshot,unit_snapshot,
      borrowed_qty,cleared_qty,cost_basis_snapshot
    ) values(
      v_borrow_id,v_product.product_code,v_product.product_name,
      coalesce(v_product.unit,''),v_qty,0,v_cost
    );

    insert into public.stock_batch_items(
      batch_id,product_code,product_name_snapshot,unit_snapshot,
      issued_qty,sold_qty_snapshot,back_sale_qty,damaged_qty,other_out_qty,
      pending_qty_snapshot,source_created_at,source_updated_at,
      purchased_issued_qty,zero_cost_issued_qty,
      purchased_pending_qty_snapshot,zero_cost_pending_qty_snapshot,
      purchased_sold_qty_snapshot,zero_cost_sold_qty_snapshot,
      purchased_back_sale_qty,zero_cost_back_sale_qty
    ) values(
      v_batch.batch_id,v_product.product_code,v_product.product_name,coalesce(v_product.unit,''),
      v_qty,0,0,0,0,
      v_qty,now(),now(),
      v_qty,0,
      v_qty,0,
      0,0,0,0
    )
    on conflict(batch_id,product_code)
    do update set
      issued_qty=public.stock_batch_items.issued_qty+excluded.issued_qty,
      pending_qty_snapshot=public.stock_batch_items.pending_qty_snapshot+excluded.pending_qty_snapshot,
      purchased_issued_qty=public.stock_batch_items.purchased_issued_qty+excluded.purchased_issued_qty,
      purchased_pending_qty_snapshot=public.stock_batch_items.purchased_pending_qty_snapshot+excluded.purchased_pending_qty_snapshot,
      product_name_snapshot=excluded.product_name_snapshot,
      unit_snapshot=excluded.unit_snapshot,
      source_updated_at=now(),
      updated_at=now();

    v_transaction_id:=public.bb_next_prefixed_id(
      'public.stock_activity'::regclass,'transaction_id','TRX',6
    );

    insert into public.stock_activity(
      transaction_id,batch_id,activity_date,activity_type,
      product_code,product_name_snapshot,qty,unit_snapshot,
      location_code,to_location_code,
      inventory_controller_staff_id,inventory_controller_name_snapshot,
      salesman_staff_id,salesman_name_snapshot,
      driver_staff_id,driver_name_snapshot,driver2_staff_id,driver2_name_snapshot,
      reference_no,note,source_created_at,movement_id,flow,movement_type,
      from_bucket,to_bucket,source_entity_type,source_id,source_name,
      customer_id,customer_name_snapshot,
      unit_cost,line_value,location_name_snapshot,client_request_id
    ) values(
      v_transaction_id,v_batch.batch_id,v_activity_date,'Borrow Stock from Customer',
      v_product.product_code,v_product.product_name,v_qty,coalesce(v_product.unit,''),
      v_batch.location_code,v_batch.location_code,
      v_controller_id,v_controller_name,
      v_batch.salesman_staff_id,v_batch.salesman_name_snapshot,
      v_batch.driver_staff_id,v_batch.driver_name_snapshot,
      v_batch.driver2_staff_id,v_batch.driver2_name_snapshot,
      v_borrow_id,v_note,now(),v_movement_id,'INFLOW','CUSTOMER_BORROW',
      'CUSTOMER_BORROW','BATCH_PENDING','CUSTOMER_BORROW',v_borrow_id,v_customer_name,
      nullif(v_customer_id,''),v_customer_name,
      v_cost,round(v_qty*v_cost,6),
      coalesce(v_batch.location_name_snapshot,v_batch.location_code),v_request_id
    );
  end loop;

  update public.stock_customer_borrows
  set total_borrowed_qty=v_total,updated_at=now()
  where borrow_id=v_borrow_id;

  update public.stock_batches b
  set issued_qty=coalesce((
        select sum(i.issued_qty)
        from public.stock_batch_items i
        where i.batch_id=b.batch_id
      ),0),
      source_updated_at=now(),
      updated_at=now()
  where b.batch_id=v_batch.batch_id;

  perform public.bb_stock_refresh_batch_status_internal(v_batch.batch_id);
  perform public.bb_stock_touch_revision_internal();

  v_response:=jsonb_build_object(
    'success',true,
    'version','CUSTOMER-BORROW-V1',
    'movementType','CUSTOMER_BORROW',
    'movementId',v_movement_id,
    'borrowId',v_borrow_id,
    'batchId',v_batch.batch_id,
    'customerId',coalesce(v_customer_id,''),
    'customerName',v_customer_name,
    'totalQty',v_total,
    'requestId',v_request_id
  );

  insert into public.stock_movement_requests(
    request_id,movement_id,response_payload,created_by
  ) values(
    v_request_id,v_movement_id,v_response,auth.uid()
  );

  return v_response;
end;
$function$
