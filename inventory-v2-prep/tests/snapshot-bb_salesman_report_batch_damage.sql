CREATE OR REPLACE FUNCTION public.bb_salesman_report_batch_damage(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
 v_user text; v_batch public.stock_batches%rowtype;
 v_request text:=nullif(trim(coalesce(p_payload->>'requestId','')),'');
 v_items jsonb:=p_payload->'items'; v_item jsonb;
 v_code text; v_qty numeric; v_balance public.stock_batch_items%rowtype;
 v_name text; v_unit text; v_cost numeric; v_move text; v_trx text;
 v_seen text[]:=array[]::text[]; v_lines jsonb:='[]'::jsonb;
begin
 if not public.bb_is_active_user() or not (public.bb_is_admin() or public.bb_has_module_access('route.sales-support-your-stock','view')) then
   raise exception 'Your Stock access required';
 end if;
 select staff_id into v_user from public.app_users where user_id=auth.uid() and active=true;
 if v_user is null then raise exception 'Salesman staff profile required'; end if;
 if v_request is null then raise exception 'Report request ID required'; end if;
 if jsonb_typeof(v_items)<>'array' or jsonb_array_length(v_items)=0 then
   raise exception 'Add at least one damaged product';
 end if;
 perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
 if exists(select 1 from public.bb_batch_damage_reports where request_id=v_request) then
   if exists(select 1 from public.bb_batch_damage_reports where request_id=v_request and reporter_user_id<>auth.uid()) then
     raise exception 'Report request ID collision';
   end if;
   return jsonb_build_object('success',true,'duplicate',true,'requestId',v_request);
 end if;
 select * into v_batch from public.stock_batches where batch_id=trim(coalesce(p_payload->>'batchId','')) for update;
 if not found or (not public.bb_is_admin() and v_batch.salesman_staff_id is distinct from v_user) then
   raise exception 'You can report damage only for your assigned batch (admins may use any batch)';
 end if;
 if upper(coalesce(v_batch.status,'OPEN')) in ('CLOSED','CANCELLED','CANCELED') then
   raise exception 'This batch is closed';
 end if;
 -- Validate entire transaction before changing any stock.
 for v_item in select value from jsonb_array_elements(v_items) loop
   v_code:=trim(coalesce(v_item->>'productCode','')); v_qty:=coalesce(nullif(v_item->>'qty','')::numeric,0);
   if v_code='' or v_code=any(v_seen) or v_qty<=0 or v_qty<>round(v_qty,4) then
     raise exception 'Invalid or duplicate damage item / quantity';
   end if;
   v_seen:=array_append(v_seen,v_code);
   select * into v_balance from public.stock_batch_items where batch_id=v_batch.batch_id and product_code=v_code for update;
   if not found then raise exception 'Product % is not in this batch',v_code; end if;
   if v_qty>coalesce(v_balance.purchased_pending_qty_snapshot,0)+0.000001 then
     raise exception '%: Report exceeds available purchased batch stock',v_code;
   end if;
 end loop;
 v_move:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'movement_id','STK',6);
 for v_item in select value from jsonb_array_elements(v_items) loop
   v_code:=trim(v_item->>'productCode');v_qty:=(v_item->>'qty')::numeric;
   select * into v_balance from public.stock_batch_items where batch_id=v_batch.batch_id and product_code=v_code for update;
   select product_name,unit into v_name,v_unit from public.products where product_code=v_code;
   v_cost:=public.bb_stock_average_cost_internal(v_code);
   update public.stock_batch_items set
     pending_qty_snapshot=pending_qty_snapshot-v_qty,
     purchased_pending_qty_snapshot=purchased_pending_qty_snapshot-v_qty,
     damaged_qty=damaged_qty+v_qty,updated_at=now(),source_updated_at=now()
   where batch_id=v_batch.batch_id and product_code=v_code;
   insert into public.bb_batch_damage_reports
    (request_id,batch_id,product_code,reported_qty,reporter_staff_id,reporter_user_id,note,movement_id)
   values (v_request,v_batch.batch_id,v_code,v_qty,v_user,auth.uid(),nullif(trim(coalesce(p_payload->>'note','')),''),v_move);
   v_trx:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'transaction_id','TRX',6);
   insert into public.stock_activity(transaction_id,batch_id,activity_date,activity_type,
     product_code,product_name_snapshot,qty,unit_snapshot,location_code,from_location_code,
     salesman_staff_id,salesman_name_snapshot,movement_id,flow,movement_type,
     from_bucket,to_bucket,damage_source,source_entity_type,source_id,source_name,
     unit_cost,line_value,client_request_id,source_created_at,note)
   values (v_trx,v_batch.batch_id,current_date,'Salesman Damage Report',
     v_code,v_name,v_qty,v_unit,v_batch.location_code,v_batch.location_code,
     v_batch.salesman_staff_id,v_batch.salesman_name_snapshot,v_move,'OUTFLOW','BATCH_DAMAGE_REPORT',
     'BATCH_PENDING','BATCH_DAMAGE_HELD','BATCH_REPORT','BATCH',
     v_batch.batch_id,coalesce(v_batch.salesman_name_snapshot,v_user),
     v_cost,round(v_cost*v_qty,6),v_request,now(),nullif(trim(coalesce(p_payload->>'note','')),''));
   v_lines:=v_lines||jsonb_build_array(jsonb_build_object('productCode',v_code,'qty',v_qty));
 end loop;
 update public.stock_batches set damaged_qty=coalesce(damaged_qty,0)+
   (select sum((x->>'qty')::numeric) from jsonb_array_elements(v_items) x),
   updated_at=now(),source_updated_at=now() where batch_id=v_batch.batch_id;
 perform public.bb_stock_refresh_batch_status_internal(v_batch.batch_id);
 perform public.bb_stock_touch_revision_internal();
 return jsonb_build_object('success',true,'requestId',v_request,'batchId',v_batch.batch_id,'movementId',v_move,'lines',v_lines);
end;$function$
