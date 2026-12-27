CREATE OR REPLACE FUNCTION public.bb_stock_edit_batch_items(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_batch_id text:=trim(coalesce(p_payload->>'batchId',''));
  v_request_id text:=nullif(trim(coalesce(p_payload->>'requestId','')),'');
  v_reason text:=nullif(trim(coalesce(p_payload->>'reason','')),'');
  v_items jsonb:=coalesce(p_payload->'items','[]'::jsonb);
  v_batch public.stock_batches%rowtype;
  v_existing public.stock_batch_edit_audit%rowtype;
  v_editor_user uuid:=auth.uid();
  v_editor_staff_id text;
  v_editor_name text;
  v_warehouse_code text;
  v_warehouse_name text;
  v_item jsonb;
  v_current public.stock_batch_items%rowtype;
  v_product public.products%rowtype;
  v_code text;
  v_new_p numeric;
  v_new_z numeric;
  v_old_p numeric;
  v_old_z numeric;
  v_delta_p numeric;
  v_delta_z numeric;
  v_min_p numeric;
  v_min_z numeric;
  v_wh_p numeric;
  v_wh_z numeric;
  v_move_id text;
  v_transaction_id text;
  v_cost numeric;
  v_before jsonb;
  v_after jsonb;
  v_seen text[]:=array[]::text[];
  v_change_count integer:=0;
  v_nonzero_count integer:=0;
  v_audit_id bigint;
begin
  if not public.bb_is_active_user()
     or not public.bb_has_module_access('Stock Management','edit') then
    raise exception 'Batch Edit access denied';
  end if;

  if not public.bb_stock_ready_internal() then
    raise exception 'Stock Supabase cutover is not ready yet';
  end if;

  perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));

  if v_batch_id='' then
    raise exception 'Batch ID is required';
  end if;

  if v_reason is null or length(v_reason)<3 then
    raise exception 'Correction Reason is required';
  end if;

  if jsonb_typeof(v_items)<>'array' then
    raise exception 'Batch Items must be an array';
  end if;

  if v_request_id is null then
    v_request_id:='BATCHEDIT-'||
      to_char(clock_timestamp() at time zone 'Asia/Phnom_Penh','YYYYMMDDHH24MISSMS')||
      '-'||substr(md5(random()::text),1,6);
  end if;

  select *
  into v_existing
  from public.stock_batch_edit_audit
  where request_id=v_request_id;

  if found then
    return jsonb_build_object(
      'success',true,
      'duplicate',true,
      'version','BATCH-EDIT-V1',
      'batchId',v_existing.batch_id,
      'editId',v_existing.edit_id,
      'requestId',v_existing.request_id
    );
  end if;

  select *
  into v_batch
  from public.stock_batches
  where batch_id=v_batch_id
  for update;

  if not found then
    raise exception 'Batch % was not found',v_batch_id;
  end if;

  if upper(coalesce(v_batch.status,'')) in ('CLOSED','CANCELLED','CANCELED') then
    raise exception 'Batch % is closed/cancelled and cannot be edited',v_batch_id;
  end if;

  if not public.bb_has_location_access(v_batch.location_code) then
    raise exception 'Batch Location access denied';
  end if;

  select u.staff_id
  into v_editor_staff_id
  from public.app_users u
  where u.user_id=v_editor_user
    and u.active=true
  limit 1;

  if v_editor_staff_id is not null then
    select s.staff_name
    into v_editor_name
    from public.staff s
    where s.staff_id=v_editor_staff_id
    limit 1;
  end if;

  v_editor_name:=coalesce(v_editor_name,'BIG BROTHER Admin');

  select a.from_location_code
  into v_warehouse_code
  from public.stock_activity a
  where a.batch_id=v_batch.batch_id
    and upper(coalesce(a.movement_type,''))='BATCH_STOCK'
    and upper(coalesce(a.from_bucket,'')) in ('WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST')
    and nullif(trim(coalesce(a.from_location_code,'')),'') is not null
  order by a.created_at,a.transaction_id
  limit 1;

  v_warehouse_code:=coalesce(
    nullif(trim(coalesce(v_warehouse_code,'')),''),
    public.bb_stock_default_warehouse_internal()
  );

  if not public.bb_has_location_access(v_warehouse_code) then
    raise exception 'Warehouse Location access denied';
  end if;

  select l.location_name
  into v_warehouse_name
  from public.locations l
  where l.location_code=v_warehouse_code;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'productCode',i.product_code,
        'purchasedIssuedQty',i.purchased_issued_qty,
        'zeroCostIssuedQty',i.zero_cost_issued_qty,
        'issuedQty',i.issued_qty,
        'purchasedRemainingQty',i.purchased_pending_qty_snapshot,
        'zeroCostRemainingQty',i.zero_cost_pending_qty_snapshot,
        'remainingQty',i.pending_qty_snapshot
      )
      order by i.product_code
    ),
    '[]'::jsonb
  )
  into v_before
  from public.stock_batch_items i
  where i.batch_id=v_batch_id;

  -- Validate requested lines and warehouse availability.
  for v_item in select value from jsonb_array_elements(v_items)
  loop
    v_code:=trim(coalesce(v_item->>'productCode',''));
    if v_code='' then raise exception 'Product Code is required'; end if;
    if v_code=any(v_seen) then raise exception 'Product % was added more than once',v_code; end if;
    v_seen:=array_append(v_seen,v_code);

    select *
    into v_product
    from public.products
    where product_code=v_code
      and coalesce(active,true)=true;

    if not found then
      raise exception 'Product % was not found or is inactive',v_code;
    end if;

    v_new_p:=greatest(coalesce(nullif(v_item->>'purchasedQty','')::numeric,0),0);
    v_new_z:=greatest(coalesce(nullif(v_item->>'zeroCostQty','')::numeric,0),0);

    if v_new_p+v_new_z>0 then v_nonzero_count:=v_nonzero_count+1; end if;

    select *
    into v_current
    from public.stock_batch_items
    where batch_id=v_batch_id and product_code=v_code
    for update;

    if found then
      v_old_p:=coalesce(v_current.purchased_issued_qty,0);
      v_old_z:=coalesce(v_current.zero_cost_issued_qty,0);
      v_min_p:=greatest(v_old_p-coalesce(v_current.purchased_pending_qty_snapshot,0),0);
      v_min_z:=greatest(v_old_z-coalesce(v_current.zero_cost_pending_qty_snapshot,0),0);

      if v_new_p+0.000001<v_min_p then
        raise exception '%: Purchased Qty cannot be below already used Qty %',
          v_product.product_name,v_min_p;
      end if;
      if v_new_z+0.000001<v_min_z then
        raise exception '%: Zero-Cost Qty cannot be below already used Qty %',
          v_product.product_name,v_min_z;
      end if;
    else
      v_old_p:=0;
      v_old_z:=0;
    end if;

    v_delta_p:=v_new_p-v_old_p;
    v_delta_z:=v_new_z-v_old_z;

    if abs(v_delta_p)>0.000001 or abs(v_delta_z)>0.000001 then
      v_change_count:=v_change_count+1;
    end if;

    if v_delta_p>0 then
      v_wh_p:=public.bb_stock_warehouse_purchased_qty_internal(v_code);
      if v_delta_p>v_wh_p+0.000001 then
        raise exception '%: Extra Purchased Qty % is greater than Warehouse Purchased %',
          v_product.product_name,v_delta_p,v_wh_p;
      end if;
    end if;

    if v_delta_z>0 then
      v_wh_z:=public.bb_stock_warehouse_zero_cost_qty_internal(v_code);
      if v_delta_z>v_wh_z+0.000001 then
        raise exception '%: Extra Zero-Cost Qty % is greater than Warehouse Zero-Cost %',
          v_product.product_name,v_delta_z,v_wh_z;
      end if;
    end if;
  end loop;

  -- Existing items omitted from payload are treated as removal requests.
  for v_current in
    select *
    from public.stock_batch_items
    where batch_id=v_batch_id
    for update
  loop
    if not (v_current.product_code=any(v_seen)) then
      v_min_p:=greatest(
        coalesce(v_current.purchased_issued_qty,0)-
        coalesce(v_current.purchased_pending_qty_snapshot,0),0
      );
      v_min_z:=greatest(
        coalesce(v_current.zero_cost_issued_qty,0)-
        coalesce(v_current.zero_cost_pending_qty_snapshot,0),0
      );
      if v_min_p>0.000001 or v_min_z>0.000001 then
        raise exception '%: this item already has used stock and cannot be removed',
          coalesce(v_current.product_name_snapshot,v_current.product_code);
      end if;
      v_change_count:=v_change_count+1;
    end if;
  end loop;

  if v_nonzero_count=0 then
    raise exception 'A Batch must keep at least one Product';
  end if;

  if v_change_count=0 then
    raise exception 'No Batch Item changes were made';
  end if;

  v_move_id:=public.bb_next_prefixed_id(
    'public.stock_activity'::regclass,'movement_id','STK',6
  );

  -- Apply existing item changes/removals.
  for v_current in
    select *
    from public.stock_batch_items
    where batch_id=v_batch_id
    for update
  loop
    select value
    into v_item
    from jsonb_array_elements(v_items)
    where trim(coalesce(value->>'productCode',''))=v_current.product_code
    limit 1;

    if found then
      v_new_p:=greatest(coalesce(nullif(v_item->>'purchasedQty','')::numeric,0),0);
      v_new_z:=greatest(coalesce(nullif(v_item->>'zeroCostQty','')::numeric,0),0);
    else
      v_new_p:=0;
      v_new_z:=0;
    end if;

    v_old_p:=coalesce(v_current.purchased_issued_qty,0);
    v_old_z:=coalesce(v_current.zero_cost_issued_qty,0);
    v_delta_p:=v_new_p-v_old_p;
    v_delta_z:=v_new_z-v_old_z;

    select *
    into v_product
    from public.products
    where product_code=v_current.product_code;

    if abs(v_delta_p)>0.000001 then
      v_cost:=public.bb_stock_average_cost_internal(v_current.product_code);
      v_transaction_id:=public.bb_next_prefixed_id(
        'public.stock_activity'::regclass,'transaction_id','TRX',6
      );

      insert into public.stock_activity(
        transaction_id,batch_id,activity_date,activity_type,
        product_code,product_name_snapshot,qty,unit_snapshot,
        location_code,from_location_code,to_location_code,
        inventory_controller_staff_id,inventory_controller_name_snapshot,
        salesman_staff_id,salesman_name_snapshot,
        driver_staff_id,driver_name_snapshot,driver2_staff_id,driver2_name_snapshot,
        reference_no,note,source_created_at,movement_id,flow,movement_type,
        from_bucket,to_bucket,source_entity_type,source_id,source_name,
        unit_cost,line_value,location_name_snapshot,client_request_id
      ) values(
        v_transaction_id,v_batch_id,current_date,
        case when v_delta_p>0 then 'Batch Correction Out' else 'Batch Correction Return' end,
        v_current.product_code,coalesce(v_current.product_name_snapshot,v_product.product_name,v_current.product_code),
        abs(v_delta_p),coalesce(v_current.unit_snapshot,v_product.unit,''),
        case when v_delta_p>0 then v_batch.location_code else v_warehouse_code end,
        case when v_delta_p>0 then v_warehouse_code else v_batch.location_code end,
        case when v_delta_p>0 then v_batch.location_code else v_warehouse_code end,
        v_editor_staff_id,v_editor_name,
        v_batch.salesman_staff_id,v_batch.salesman_name_snapshot,
        v_batch.driver_staff_id,v_batch.driver_name_snapshot,
        v_batch.driver2_staff_id,v_batch.driver2_name_snapshot,
        v_request_id,v_reason,now(),v_move_id,
        case when v_delta_p>0 then 'OUTFLOW' else 'INFLOW' end,
        'BATCH_EDIT',
        case when v_delta_p>0 then 'WAREHOUSE_GOOD' else 'BATCH_PENDING' end,
        case when v_delta_p>0 then 'BATCH_PENDING' else 'WAREHOUSE_GOOD' end,
        'BATCH_EDIT',v_batch_id,'Batch Item Correction',
        v_cost,round(abs(v_delta_p)*v_cost,6),
        case when v_delta_p>0
          then coalesce(v_batch.location_name_snapshot,v_batch.location_code)
          else coalesce(v_warehouse_name,v_warehouse_code)
        end,
        v_request_id
      );
    end if;

    if abs(v_delta_z)>0.000001 then
      v_transaction_id:=public.bb_next_prefixed_id(
        'public.stock_activity'::regclass,'transaction_id','TRX',6
      );

      insert into public.stock_activity(
        transaction_id,batch_id,activity_date,activity_type,
        product_code,product_name_snapshot,qty,unit_snapshot,
        location_code,from_location_code,to_location_code,
        inventory_controller_staff_id,inventory_controller_name_snapshot,
        salesman_staff_id,salesman_name_snapshot,
        driver_staff_id,driver_name_snapshot,driver2_staff_id,driver2_name_snapshot,
        reference_no,note,source_created_at,movement_id,flow,movement_type,
        from_bucket,to_bucket,source_entity_type,source_id,source_name,
        unit_cost,line_value,location_name_snapshot,client_request_id
      ) values(
        v_transaction_id,v_batch_id,current_date,
        case when v_delta_z>0 then 'Batch Correction Out' else 'Batch Correction Return' end,
        v_current.product_code,coalesce(v_current.product_name_snapshot,v_product.product_name,v_current.product_code),
        abs(v_delta_z),coalesce(v_current.unit_snapshot,v_product.unit,''),
        case when v_delta_z>0 then v_batch.location_code else v_warehouse_code end,
        case when v_delta_z>0 then v_warehouse_code else v_batch.location_code end,
        case when v_delta_z>0 then v_batch.location_code else v_warehouse_code end,
        v_editor_staff_id,v_editor_name,
        v_batch.salesman_staff_id,v_batch.salesman_name_snapshot,
        v_batch.driver_staff_id,v_batch.driver_name_snapshot,
        v_batch.driver2_staff_id,v_batch.driver2_name_snapshot,
        v_request_id,v_reason,now(),v_move_id,
        case when v_delta_z>0 then 'OUTFLOW' else 'INFLOW' end,
        'BATCH_EDIT',
        case when v_delta_z>0 then 'WAREHOUSE_ZERO_COST' else 'BATCH_ZERO_COST' end,
        case when v_delta_z>0 then 'BATCH_ZERO_COST' else 'WAREHOUSE_ZERO_COST' end,
        'BATCH_EDIT',v_batch_id,'Batch Item Correction',
        0,0,
        case when v_delta_z>0
          then coalesce(v_batch.location_name_snapshot,v_batch.location_code)
          else coalesce(v_warehouse_name,v_warehouse_code)
        end,
        v_request_id
      );
    end if;

    if v_new_p+v_new_z<=0.000001 then
      delete from public.stock_batch_items
      where batch_id=v_batch_id and product_code=v_current.product_code;
    else
      update public.stock_batch_items
      set
        purchased_issued_qty=v_new_p,
        zero_cost_issued_qty=v_new_z,
        issued_qty=v_new_p+v_new_z,
        purchased_pending_qty_snapshot=
          greatest(coalesce(purchased_pending_qty_snapshot,0)+v_delta_p,0),
        zero_cost_pending_qty_snapshot=
          greatest(coalesce(zero_cost_pending_qty_snapshot,0)+v_delta_z,0),
        pending_qty_snapshot=
          greatest(coalesce(pending_qty_snapshot,0)+v_delta_p+v_delta_z,0),
        source_updated_at=now(),
        updated_at=now()
      where batch_id=v_batch_id and product_code=v_current.product_code;
    end if;
  end loop;

  -- Add new products.
  for v_item in select value from jsonb_array_elements(v_items)
  loop
    v_code:=trim(v_item->>'productCode');

    if exists(
      select 1 from public.stock_batch_items
      where batch_id=v_batch_id and product_code=v_code
    ) then
      continue;
    end if;

    v_new_p:=greatest(coalesce(nullif(v_item->>'purchasedQty','')::numeric,0),0);
    v_new_z:=greatest(coalesce(nullif(v_item->>'zeroCostQty','')::numeric,0),0);
    if v_new_p+v_new_z<=0.000001 then continue; end if;

    select * into v_product
    from public.products
    where product_code=v_code;

    insert into public.stock_batch_items(
      batch_id,product_code,product_name_snapshot,unit_snapshot,
      issued_qty,purchased_issued_qty,zero_cost_issued_qty,
      sold_qty_snapshot,purchased_sold_qty_snapshot,zero_cost_sold_qty_snapshot,
      back_sale_qty,purchased_back_sale_qty,zero_cost_back_sale_qty,
      damaged_qty,other_out_qty,
      pending_qty_snapshot,purchased_pending_qty_snapshot,zero_cost_pending_qty_snapshot,
      source_created_at,source_updated_at
    ) values(
      v_batch_id,v_product.product_code,v_product.product_name,coalesce(v_product.unit,''),
      v_new_p+v_new_z,v_new_p,v_new_z,
      0,0,0,0,0,0,0,0,
      v_new_p+v_new_z,v_new_p,v_new_z,
      now(),now()
    );

    if v_new_p>0 then
      v_cost:=public.bb_stock_average_cost_internal(v_product.product_code);
      v_transaction_id:=public.bb_next_prefixed_id(
        'public.stock_activity'::regclass,'transaction_id','TRX',6
      );
      insert into public.stock_activity(
        transaction_id,batch_id,activity_date,activity_type,
        product_code,product_name_snapshot,qty,unit_snapshot,
        location_code,from_location_code,to_location_code,
        inventory_controller_staff_id,inventory_controller_name_snapshot,
        salesman_staff_id,salesman_name_snapshot,
        driver_staff_id,driver_name_snapshot,driver2_staff_id,driver2_name_snapshot,
        reference_no,note,source_created_at,movement_id,flow,movement_type,
        from_bucket,to_bucket,source_entity_type,source_id,source_name,
        unit_cost,line_value,location_name_snapshot,client_request_id
      ) values(
        v_transaction_id,v_batch_id,current_date,'Batch Correction Out',
        v_product.product_code,v_product.product_name,v_new_p,coalesce(v_product.unit,''),
        v_batch.location_code,v_warehouse_code,v_batch.location_code,
        v_editor_staff_id,v_editor_name,
        v_batch.salesman_staff_id,v_batch.salesman_name_snapshot,
        v_batch.driver_staff_id,v_batch.driver_name_snapshot,
        v_batch.driver2_staff_id,v_batch.driver2_name_snapshot,
        v_request_id,v_reason,now(),v_move_id,'OUTFLOW','BATCH_EDIT',
        'WAREHOUSE_GOOD','BATCH_PENDING','BATCH_EDIT',v_batch_id,'Batch Item Correction',
        v_cost,round(v_new_p*v_cost,6),
        coalesce(v_batch.location_name_snapshot,v_batch.location_code),v_request_id
      );
    end if;

    if v_new_z>0 then
      v_transaction_id:=public.bb_next_prefixed_id(
        'public.stock_activity'::regclass,'transaction_id','TRX',6
      );
      insert into public.stock_activity(
        transaction_id,batch_id,activity_date,activity_type,
        product_code,product_name_snapshot,qty,unit_snapshot,
        location_code,from_location_code,to_location_code,
        inventory_controller_staff_id,inventory_controller_name_snapshot,
        salesman_staff_id,salesman_name_snapshot,
        driver_staff_id,driver_name_snapshot,driver2_staff_id,driver2_name_snapshot,
        reference_no,note,source_created_at,movement_id,flow,movement_type,
        from_bucket,to_bucket,source_entity_type,source_id,source_name,
        unit_cost,line_value,location_name_snapshot,client_request_id
      ) values(
        v_transaction_id,v_batch_id,current_date,'Batch Correction Out',
        v_product.product_code,v_product.product_name,v_new_z,coalesce(v_product.unit,''),
        v_batch.location_code,v_warehouse_code,v_batch.location_code,
        v_editor_staff_id,v_editor_name,
        v_batch.salesman_staff_id,v_batch.salesman_name_snapshot,
        v_batch.driver_staff_id,v_batch.driver_name_snapshot,
        v_batch.driver2_staff_id,v_batch.driver2_name_snapshot,
        v_request_id,v_reason,now(),v_move_id,'OUTFLOW','BATCH_EDIT',
        'WAREHOUSE_ZERO_COST','BATCH_ZERO_COST','BATCH_EDIT',v_batch_id,'Batch Item Correction',
        0,0,coalesce(v_batch.location_name_snapshot,v_batch.location_code),v_request_id
      );
    end if;
  end loop;

  update public.stock_batches b
  set issued_qty=coalesce((
        select sum(i.issued_qty)
        from public.stock_batch_items i
        where i.batch_id=b.batch_id
      ),0),
      updated_at=now(),
      source_updated_at=now()
  where b.batch_id=v_batch_id;

  perform public.bb_stock_refresh_batch_status_internal(v_batch_id);

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'productCode',i.product_code,
        'purchasedIssuedQty',i.purchased_issued_qty,
        'zeroCostIssuedQty',i.zero_cost_issued_qty,
        'issuedQty',i.issued_qty,
        'purchasedRemainingQty',i.purchased_pending_qty_snapshot,
        'zeroCostRemainingQty',i.zero_cost_pending_qty_snapshot,
        'remainingQty',i.pending_qty_snapshot
      )
      order by i.product_code
    ),
    '[]'::jsonb
  )
  into v_after
  from public.stock_batch_items i
  where i.batch_id=v_batch_id;

  insert into public.stock_batch_edit_audit(
    request_id,batch_id,reason,
    edited_by_user_id,edited_by_staff_id,edited_by_name,
    before_payload,after_payload
  ) values(
    v_request_id,v_batch_id,v_reason,
    v_editor_user,v_editor_staff_id,v_editor_name,
    v_before,v_after
  )
  returning edit_id into v_audit_id;

  return jsonb_build_object(
    'success',true,
    'version','BATCH-EDIT-V1',
    'batchId',v_batch_id,
    'movementId',v_move_id,
    'editId',v_audit_id,
    'requestId',v_request_id,
    'reason',v_reason
  );
end;
$function$
