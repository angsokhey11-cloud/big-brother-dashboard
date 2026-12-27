CREATE OR REPLACE FUNCTION public.bb_batch_damage_pending(p_batch_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_user text; v_batch public.stock_batches%rowtype; v_lines jsonb;
begin
 if not public.bb_is_active_user() then raise exception 'Active login required'; end if;
 select staff_id into v_user from public.app_users where user_id=auth.uid() and active=true;
 select * into v_batch from public.stock_batches where batch_id=p_batch_id;
 if not found then raise exception 'Batch not found'; end if;
 if not ((public.bb_is_admin() or public.bb_stock_keyin_route_access('view'))
     or (v_user=v_batch.salesman_staff_id and public.bb_has_module_access('route.sales-support-your-stock','view'))) then
   raise exception 'Batch damage access denied';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object(
   'productCode',t.product_code,'productName',coalesce(p.product_name,t.product_code),
   'unit',coalesce(p.unit,''),'reportedQty',t.reported_qty,
   'receivedQty',t.received_qty,'currentDamageQty',t.current_damage_qty,
   'lastReportAt',t.last_report_at
 ) order by coalesce(p.product_name,t.product_code)),'[]'::jsonb)
 into v_lines
 from (
  select product_code,sum(reported_qty)::numeric reported_qty,
   sum(received_qty)::numeric received_qty,
   sum(reported_qty-received_qty)::numeric current_damage_qty,
   max(reported_at) last_report_at
  from public.bb_batch_damage_reports
  where batch_id=p_batch_id group by product_code
  having sum(reported_qty-received_qty)>0
 ) t left join public.products p on p.product_code=t.product_code;
 return jsonb_build_object('success',true,'batchId',p_batch_id,
  'salesmanName',coalesce(v_batch.salesman_name_snapshot,v_batch.salesman_staff_id),
  'locationName',coalesce(v_batch.location_name_snapshot,v_batch.location_code),'items',v_lines);
end;$function$
