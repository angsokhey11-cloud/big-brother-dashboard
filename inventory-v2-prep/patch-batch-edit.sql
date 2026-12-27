-- Exact source lease. The existing RPC continues to own authorization,
-- technical movement/snapshot updates, audit and BF locking.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_edit_batch_items(jsonb)'::regprocedure); old_d text;
begin
 if md5(d)<>'e8357fac1375834a8817e40088073952' then raise exception 'Batch item edit source changed';end if;
 old_d:=d;
 d:=replace(d,$old$  if v_request_id is null then$old$,$new$  if (select enabled from bb_inventory_v2.control where singleton) and (v_request_id is null or auth.uid() is null or p_payload->>'inventoryCostVersion' is distinct from '2') then
    raise exception 'Unified batch correction requires updated client and request ID';
  end if;
  if v_request_id is null then$new$);
 if d=old_d then raise exception 'Batch item request anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$  if found then
    return jsonb_build_object(
      'success',true,
      'duplicate',true,$old$,$new$  if found then
    if (select enabled from bb_inventory_v2.control where singleton) and not exists(
      select 1 from bb_inventory_v2.batch_edit_request r where r.request_id=v_request_id and r.actor=auth.uid() and r.fingerprint=md5(p_payload::text))
    then raise exception 'Batch correction request reused with different actor or payload';end if;
    if (select enabled from bb_inventory_v2.control where singleton) then
      return jsonb_build_object('success',true,'duplicate',true,'inventoryCostVersion',2,
        'batchId',v_existing.batch_id,'editId',v_existing.edit_id,'requestId',v_existing.request_id,
        'movementId',(select r.movement_id from bb_inventory_v2.batch_edit_request r where r.request_id=v_request_id));
    end if;
    return jsonb_build_object(
      'success',true,
      'duplicate',true,$new$);
 if d=old_d then raise exception 'Batch item retry anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$  -- Validate requested lines and warehouse availability.$old$,$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    v_items:=bb_inventory_v2.batch_edit_items(p_payload,v_batch_id,v_warehouse_code);
  end if;
  -- Validate requested lines and warehouse availability.$new$);
 if d=old_d then raise exception 'Batch item canonical adjustment anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$  update public.stock_batches b
  set issued_qty=coalesce(($old$,$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    perform bb_inventory_v2.record_batch_edit(p_payload,v_batch_id,v_warehouse_code,v_request_id,v_move_id);
  end if;
  update public.stock_batches b
  set issued_qty=coalesce(($new$);
 if d=old_d then raise exception 'Batch item expiry recording anchor missing';end if;
 d:=replace(d,'v_batch_id,current_date,','v_batch_id,case when (select enabled from bb_inventory_v2.control where singleton) then (now() at time zone ''Asia/Phnom_Penh'')::date else current_date end,');
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_batch_edit_options(text)'::regprocedure); old_d text;
begin
 if md5(d)<>'402efd552f437d2f0d6a80e53d16da97' then raise exception 'Batch item option source changed';end if;
 old_d:=d;
 d:=replace(d,$old$    'items',v_items,
    'products',v_products$old$,$new$    'inventoryCostVersion',case when (select enabled from bb_inventory_v2.control where singleton) then 2 else 1 end,
    'warehousePlan',case when (select enabled from bb_inventory_v2.control where singleton) then bb_inventory_v2.scope_plan('W:'||v_warehouse_code) end,
    'batchPlan',case when (select enabled from bb_inventory_v2.control where singleton) then bb_inventory_v2.scope_plan('B:'||v_batch.batch_id) end,
    'items',v_items,
    'products',v_products$new$);
 if d=old_d then raise exception 'Batch item options anchor missing';end if;
 execute d;
end $patch$;
-- Batch identity stays stable on authorized routing changes. The existing
-- audit records current header corrections; historical movements retain
-- original location/staff snapshots when V2 is enabled.
do $patch$
declare d text; old_d text; sig text; expected text;
begin
 for sig,expected in select * from (values
  ('public.bb_stock_edit_batch_header(jsonb)','8c4f74c65797f261fced46b8aa741f68'),
  ('public.bb_stock_edit_batch_location(jsonb)','0e3915e8d9ac3ee80c71d285c95ea1d1')) x(sig,expected)
 loop
  d:=pg_get_functiondef(sig::regprocedure);
  if md5(d)<>expected then raise exception 'Batch routing source changed: %',sig;end if;
  old_d:=d;
  d:=replace(d,$old$  update public.stock_activity a
  set $old$,$new$  if not (select enabled from bb_inventory_v2.control where singleton) then
  update public.stock_activity a
  set $new$);
  if d=old_d then raise exception 'Batch historical route update anchor missing: %',sig;end if;
  old_d:=d;
  d:=replace(d,$old$  where a.batch_id=v_batch_id;

  v_after:=$old$,$new$  where a.batch_id=v_batch_id;
  end if;

  v_after:=$new$);
  if d=old_d then raise exception 'Batch historical route close anchor missing: %',sig;end if;
  old_d:=d;
  d:=replace(d,$old$  if found then
    return jsonb_build_object($old$,$new$  if found then
    if (select enabled from bb_inventory_v2.control where singleton) and (
      v_existing.edited_by_user_id is distinct from v_editor_user
      or v_existing.batch_id is distinct from v_batch_id
      or v_existing.reason is distinct from v_reason
      or v_existing.after_payload->>'locationCode' is distinct from v_new_location
      or not public.bb_has_location_access(v_existing.after_payload->>'locationCode')
      or not public.bb_has_location_access(v_existing.before_payload->>'locationCode')
      ROUTE_HEADER_CHECK
    ) then raise exception 'Batch routing request reused with different actor, access or payload';end if;
    return jsonb_build_object($new$);
  if d=old_d then raise exception 'Batch routing retry anchor missing: %',sig;end if;
  d:=replace(d,'ROUTE_HEADER_CHECK',case when sig like '%header%' then $header$
      or v_existing.after_payload->>'salesmanStaffId' is distinct from v_salesman_id
      or v_existing.after_payload->>'driverStaffId' is distinct from v_driver_id
      or coalesce(v_existing.after_payload->>'driver2StaffId','') is distinct from coalesce(v_driver2_id,'')
      $header$ else '' end);
  execute d;
 end loop;
end $patch$;
commit;
