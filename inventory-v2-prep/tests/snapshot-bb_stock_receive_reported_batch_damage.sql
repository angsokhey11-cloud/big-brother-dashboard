CREATE OR REPLACE FUNCTION public.bb_stock_receive_reported_batch_damage(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
 v_request text:=nullif(trim(coalesce(p_payload->>'requestId','')),'');
 v_batch public.stock_batches%rowtype;
 v_id text:=trim(coalesce(p_payload->>'batchId',''));
 v_wh text:=coalesce(nullif(trim(coalesce(p_payload->>'warehouseLocationCode','')),''),public.bb_stock_default_warehouse_internal());
 v_wh_name text; v_controller text:=nullif(trim(coalesce(p_payload->>'inventoryControllerStaffId','')),'');
 v_controller_name text; v_item jsonb; v_items jsonb:=p_payload->'items';
 v_code text;v_qty numeric;v_available numeric;v_unallocated numeric;
 v_report public.bb_batch_damage_reports%rowtype;
 v_move text;v_trx text;v_name text;v_unit text;v_cost numeric;
 v_lines jsonb:='[]'::jsonb;v_seen text[]:=array[]::text[];
 v_existing public.stock_movement_requests%rowtype;v_response jsonb;
begin
 if not public.bb_is_active_user() or not public.bb_stock_keyin_route_access('create') then
   raise exception 'Warehouse stock key-in create access denied';
 end if;
 if not public.bb_stock_ready_internal() then raise exception 'Stock cutover not ready';end if;
 if v_request is null or v_id='' then raise exception 'Request and Batch ID required';end if;
 if jsonb_typeof(v_items)<>'array' or jsonb_array_length(v_items)=0 then
   raise exception 'Select at least one reported damaged product to receive';
 end if;
 perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
 select * into v_existing from public.stock_movement_requests where request_id=v_request;
 if found then return v_existing.response_payload||jsonb_build_object('duplicate',true);end if;
 select * into v_batch from public.stock_batches where batch_id=v_id for update;
 if not found then raise exception 'Batch not found';end if;
 if not public.bb_has_location_access(v_wh) then raise exception 'Warehouse location access denied';end if;
 select location_name into v_wh_name from public.locations where location_code=v_wh and active=true;
 if not found then raise exception 'Active warehouse location required';end if;
 if v_controller is null then raise exception 'Inventory controller required';end if;
 select staff_name into v_controller_name from public.staff where staff_id=v_controller and lower(coalesce(status,'active'))='active';
 if not found then raise exception 'Active inventory controller required';end if;
 for v_item in select value from jsonb_array_elements(v_items) loop
   v_code:=trim(coalesce(v_item->>'productCode',''));v_qty:=coalesce(nullif(v_item->>'qty','')::numeric,0);
   if v_code='' or v_code=any(v_seen) or v_qty<=0 or v_qty<>round(v_qty,4) then
     raise exception 'Invalid or duplicate receipt product/quantity';
   end if;
   v_seen:=array_append(v_seen,v_code);
   select coalesce(sum(reported_qty-received_qty),0) into v_available
     from public.bb_batch_damage_reports where batch_id=v_id and product_code=v_code;
   if v_qty>v_available+0.000001 then
     raise exception '%: Warehouse receipt % exceeds reported pending damage %',v_code,v_qty,v_available;
   end if;
 end loop;
 v_move:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'movement_id','STK',6);
 for v_item in select value from jsonb_array_elements(v_items) loop
   v_code:=trim(v_item->>'productCode');v_qty:=(v_item->>'qty')::numeric;
   v_unallocated:=v_qty;
   for v_report in
      select * from public.bb_batch_damage_reports
      where batch_id=v_id and product_code=v_code and reported_qty>received_qty
      order by reported_at,report_id for update
   loop
     exit when v_unallocated<=0.000001;
     v_available:=least(v_unallocated,v_report.reported_qty-v_report.received_qty);
     update public.bb_batch_damage_reports set received_qty=received_qty+v_available where report_id=v_report.report_id;
     insert into public.bb_batch_damage_receipts(request_id,report_id,qty,receiver_user_id,
        receiver_staff_id,movement_id,note)
     values(v_request,v_report.report_id,v_available,auth.uid(),v_controller,v_move,nullif(trim(coalesce(p_payload->>'note','')),''));
     v_unallocated:=v_unallocated-v_available;
   end loop;
   if v_unallocated>0.000001 then raise exception 'Concurrent damage receipt exceeded available report';end if;
   select product_name,unit into v_name,v_unit from public.products where product_code=v_code;
   v_cost:=public.bb_stock_average_cost_internal(v_code);
   v_trx:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'transaction_id','TRX',6);
   insert into public.stock_activity(transaction_id,batch_id,activity_date,activity_type,
    product_code,product_name_snapshot,qty,unit_snapshot,location_code,from_location_code,to_location_code,
    inventory_controller_staff_id,inventory_controller_name_snapshot,salesman_staff_id,salesman_name_snapshot,
    movement_id,flow,movement_type,from_bucket,to_bucket,damage_source,
    source_entity_type,source_id,source_name,unit_cost,line_value,
    reference_no,note,client_request_id,source_created_at,location_name_snapshot)
   values(v_trx,v_id,coalesce(nullif(p_payload->>'activityDate','')::date,current_date),
    'Damaged Stock Warehouse Receipt',v_code,v_name,v_qty,v_unit,v_wh,v_batch.location_code,v_wh,
    v_controller,v_controller_name,v_batch.salesman_staff_id,v_batch.salesman_name_snapshot,
    v_move,'INFLOW','STOCK_DAMAGE','BATCH_DAMAGE_HELD','DAMAGED','BATCH_RECEIPT',
    'BATCH',v_id,coalesce(v_batch.salesman_name_snapshot,v_batch.salesman_staff_id),
    v_cost,round(v_cost*v_qty,6),nullif(trim(coalesce(p_payload->>'referenceNo','')),''),
    nullif(trim(coalesce(p_payload->>'note','')),''),v_request,now(),v_wh_name);
   v_lines:=v_lines||jsonb_build_array(jsonb_build_object(
      'productCode',v_code,'productName',v_name,'qty',v_qty));
 end loop;
 perform public.bb_stock_touch_revision_internal();
 v_response:=jsonb_build_object('success',true,'requestId',v_request,'movementId',v_move,
  'batchId',v_id,'lines',v_lines,'message','Reported batch damage received at warehouse without deducting batch stock again.');
 insert into public.stock_movement_requests(request_id,movement_id,response_payload,created_by)
 values(v_request,v_move,v_response,auth.uid());
 return v_response;
end;$function$
