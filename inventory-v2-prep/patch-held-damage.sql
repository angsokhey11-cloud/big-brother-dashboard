-- Exact-source development-only patches.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_salesman_report_batch_damage(jsonb)'::regprocedure);old_d text;
begin
 if md5(d)<>'d0bf62bb90171bcdf2f3a850136a6795' then raise exception 'Legacy definition changed: bb_salesman_report_batch_damage';end if;
 old_d:=d; d:=replace(d,$old$ v_seen text[]:=$old$,$new$ v_v2 boolean:=(select enabled from bb_inventory_v2.control where singleton);
 v_retry jsonb;v_paid numeric;v_free numeric;v_split record;v_line integer:=0;v_response jsonb;v_day date:=(now() at time zone 'Asia/Phnom_Penh')::date;
 v_seen text[]:=$new$);
 if d=old_d then raise exception 'Missing bb_salesman_report_batch_damage anchor 0';end if;
 old_d:=d; d:=replace(d,$old$ if exists(select 1 from public.bb_batch_damage_reports where request_id=v_request) then$old$,$new$ if v_v2 then
  v_retry:=bb_inventory_v2.damage_retry(v_request,'REPORT',p_payload);
  if v_retry is not null then return v_retry;end if;
  if exists(select 1 from public.bb_batch_damage_reports where request_id=v_request) then raise exception 'Legacy damage request cannot be replayed in V2';end if;
 end if;
 if exists(select 1 from public.bb_batch_damage_reports where request_id=v_request) then$new$);
 if d=old_d then raise exception 'Missing bb_salesman_report_batch_damage anchor 1';end if;
 old_d:=d; d:=replace(d,$old$ -- Validate entire transaction before changing any stock.$old$,$new$ if v_v2 then perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||x.code,0)) from
   (select distinct value->>'productCode' code from jsonb_array_elements(v_items) order by 1) x;end if;
 -- Validate entire transaction before changing any stock.$new$);
 if d=old_d then raise exception 'Missing bb_salesman_report_batch_damage anchor 2';end if;
 old_d:=d; d:=replace(d,$old$   if v_qty>coalesce(v_balance.purchased_pending_qty_snapshot,0)+0.000001 then$old$,$new$   if v_v2 then
     perform bb_inventory_v2.plan_damage_report(v_batch.batch_id,v_item,v_balance.purchased_pending_qty_snapshot,v_balance.zero_cost_pending_qty_snapshot);
   elsif v_qty>coalesce(v_balance.purchased_pending_qty_snapshot,0)+0.000001 then$new$);
 if d=old_d then raise exception 'Missing bb_salesman_report_batch_damage anchor 3';end if;
 old_d:=d; d:=replace(d,$old$   v_cost:=public.bb_stock_average_cost_internal(v_code);$old$,$new$   v_cost:=public.bb_stock_average_cost_internal(v_code);
   v_paid:=v_qty;v_free:=0;
   if v_v2 then
     v_paid:=bb_inventory_v2.plan_damage_report(v_batch.batch_id,v_item,v_balance.purchased_pending_qty_snapshot,v_balance.zero_cost_pending_qty_snapshot);
     v_free:=v_qty-v_paid;
     v_line:=bb_inventory_v2.write_damage_report_parts(v_request,v_move,v_batch.batch_id,v_item,v_line);
   end if;$new$);
 if d=old_d then raise exception 'Missing bb_salesman_report_batch_damage anchor 4';end if;
 old_d:=d; d:=replace(d,$old$purchased_pending_qty_snapshot=purchased_pending_qty_snapshot-v_qty,$old$,$new$purchased_pending_qty_snapshot=purchased_pending_qty_snapshot-v_paid,
     zero_cost_pending_qty_snapshot=case when v_v2 then zero_cost_pending_qty_snapshot-v_free else zero_cost_pending_qty_snapshot end,$new$);
 if d=old_d then raise exception 'Missing bb_salesman_report_batch_damage anchor 5';end if;
 old_d:=d; d:=replace(d,$old$   v_trx:=public.bb_next_prefixed_id$old$,$new$   for v_split in select * from (values(v_paid,'BATCH_PENDING'::text,v_cost),(v_free,'BATCH_ZERO_COST'::text,0::numeric)) s(q,bucket,cost) where q>0 loop
   v_trx:=public.bb_next_prefixed_id$new$);
 if d=old_d then raise exception 'Missing bb_salesman_report_batch_damage anchor 6';end if;
 old_d:=d; d:=replace(d,$old$values (v_trx,v_batch.batch_id,current_date,'Salesman Damage Report',
     v_code,v_name,v_qty$old$,$new$values (v_trx,v_batch.batch_id,case when v_v2 then v_day else current_date end,'Salesman Damage Report',
     v_code,v_name,v_split.q$new$);
 if d=old_d then raise exception 'Missing bb_salesman_report_batch_damage anchor 7';end if;
 old_d:=d; d:=replace(d,$old$     'BATCH_PENDING','BATCH_DAMAGE_HELD'$old$,$new$     v_split.bucket,'BATCH_DAMAGE_HELD'$new$);
 if d=old_d then raise exception 'Missing bb_salesman_report_batch_damage anchor 8';end if;
 old_d:=d; d:=replace(d,$old$     v_cost,round(v_cost*v_qty,6),v_request,now(),nullif(trim(coalesce(p_payload->>'note','')),''));$old$,$new$     v_split.cost,round(v_split.cost*v_split.q,6),v_request,now(),nullif(trim(coalesce(p_payload->>'note','')),''));
   end loop;$new$);
 if d=old_d then raise exception 'Missing bb_salesman_report_batch_damage anchor 9';end if;
 old_d:=d; d:=replace(d,$old$ return jsonb_build_object('success',true,'requestId',v_request,'batchId',v_batch.batch_id,'movementId',v_move,'lines',v_lines);$old$,$new$ v_response:=jsonb_build_object('success',true,'requestId',v_request,'batchId',v_batch.batch_id,'movementId',v_move,'lines',v_lines);
 if v_v2 then insert into bb_inventory_v2.held_damage_request values(v_request,auth.uid(),'REPORT',p_payload,v_response);end if;
 return v_response;$new$);
 if d=old_d then raise exception 'Missing bb_salesman_report_batch_damage anchor 10';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_receive_reported_batch_damage(jsonb)'::regprocedure);old_d text;
begin
 if md5(d)<>'df13ac87d5b0596a2723b51020387451' then raise exception 'Legacy definition changed: bb_stock_receive_reported_batch_damage';end if;
 old_d:=d; d:=replace(d,$old$ v_existing public.stock_movement_requests%rowtype;v_response jsonb;$old$,$new$ v_existing public.stock_movement_requests%rowtype;v_response jsonb;
 v_v2 boolean:=(select enabled from bb_inventory_v2.control where singleton);v_retry jsonb;v_value numeric;v_day date;$new$);
 if d=old_d then raise exception 'Missing bb_stock_receive_reported_batch_damage anchor 0';end if;
 old_d:=d; d:=replace(d,$old$ if found then return v_existing.response_payload||jsonb_build_object('duplicate',true);end if;$old$,$new$ if found then
   if v_v2 then
     v_retry:=bb_inventory_v2.damage_retry(v_request,'RECEIVE',p_payload);
     if v_retry is null then raise exception 'Legacy damage receipt request cannot be replayed in V2';end if;
     return v_retry;
   end if;
   return v_existing.response_payload||jsonb_build_object('duplicate',true);
 end if;
 if v_v2 then
   v_controller:=public.bb_actor_staff_id();
   v_day:=coalesce(nullif(p_payload->>'activityDate','')::date,(now() at time zone 'Asia/Phnom_Penh')::date);
   perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||x.code,0)) from
    (select distinct value->>'productCode' code from jsonb_array_elements(v_items) order by 1) x;
 end if;$new$);
 if d=old_d then raise exception 'Missing bb_stock_receive_reported_batch_damage anchor 1';end if;
 old_d:=d; d:=replace(d,$old$   v_unallocated:=v_qty;$old$,$new$   if not v_v2 then
   v_unallocated:=v_qty;$new$);
 if d=old_d then raise exception 'Missing bb_stock_receive_reported_batch_damage anchor 2';end if;
 old_d:=d; d:=replace(d,$old$   if v_unallocated>0.000001 then raise exception 'Concurrent damage receipt exceeded available report';end if;$old$,$new$   if v_unallocated>0.000001 then raise exception 'Concurrent damage receipt exceeded available report';end if;
   end if;$new$);
 if d=old_d then raise exception 'Missing bb_stock_receive_reported_batch_damage anchor 3';end if;
 old_d:=d; d:=replace(d,$old$   insert into public.stock_activity(transaction_id$old$,$new$   if v_v2 then
     v_value:=bb_inventory_v2.receive_reported_parts(v_request,v_move,v_id,v_wh,v_item,nullif(trim(coalesce(p_payload->>'note','')),''),v_controller,v_day,v_trx,v_wh);
     v_cost:=round(v_value/v_qty,4);
   end if;
   insert into public.stock_activity(transaction_id$new$);
 if d=old_d then raise exception 'Missing bb_stock_receive_reported_batch_damage anchor 4';end if;
 old_d:=d; d:=replace(d,$old$values(v_trx,v_id,coalesce(nullif(p_payload->>'activityDate','')::date,current_date),$old$,$new$values(v_trx,v_id,case when v_v2 then v_day else coalesce(nullif(p_payload->>'activityDate','')::date,current_date) end,$new$);
 if d=old_d then raise exception 'Missing bb_stock_receive_reported_batch_damage anchor 5';end if;
 old_d:=d; d:=replace(d,$old$v_cost,round(v_cost*v_qty,6),nullif$old$,$new$v_cost,case when v_v2 then round(v_value,2) else round(v_cost*v_qty,6) end,nullif$new$);
 if d=old_d then raise exception 'Missing bb_stock_receive_reported_batch_damage anchor 6';end if;
 old_d:=d; d:=replace(d,$old$ return v_response;$old$,$new$ if v_v2 then insert into bb_inventory_v2.held_damage_request values(v_request,auth.uid(),'RECEIVE',p_payload,v_response);end if;
 return v_response;$new$);
 if d=old_d then raise exception 'Missing bb_stock_receive_reported_batch_damage anchor 7';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_batch_damage_pending(text)'::regprocedure);old_d text;
begin
 if md5(d)<>'0746fb49a00a76922a36a8cc439a13db' then raise exception 'Legacy definition changed: bb_batch_damage_pending';end if;
 old_d:=d;d:=replace(d,$old$ return jsonb_build_object('success',true,'batchId',p_batch_id,
  'salesmanName',coalesce(v_batch.salesman_name_snapshot,v_batch.salesman_staff_id),
  'locationName',coalesce(v_batch.location_name_snapshot,v_batch.location_code),'items',v_lines);$old$,$new$ if (select enabled from bb_inventory_v2.control where singleton) then
  return jsonb_build_object('success',true,'batchId',p_batch_id,
   'salesmanName',coalesce(v_batch.salesman_name_snapshot,v_batch.salesman_staff_id),
   'locationName',coalesce(v_batch.location_name_snapshot,v_batch.location_code))||
   bb_inventory_v2.damage_pending_payload(p_batch_id,v_lines,public.bb_is_admin() or (v_user=v_batch.salesman_staff_id and public.bb_has_module_access('route.sales-support-your-stock','view')));
 end if;
 return jsonb_build_object('success',true,'batchId',p_batch_id,
  'salesmanName',coalesce(v_batch.salesman_name_snapshot,v_batch.salesman_staff_id),
  'locationName',coalesce(v_batch.location_name_snapshot,v_batch.location_code),'items',v_lines);$new$);
 if d=old_d then raise exception 'Missing batch damage pending anchor';end if;
 execute d;
end $patch$;
commit;
