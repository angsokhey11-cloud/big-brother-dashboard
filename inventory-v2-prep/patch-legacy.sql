-- Exact-source gated patch set. DEVELOPMENT ONLY, never run until full schema acceptance.
-- Uses hashes captured read-only from live 27-Dec-2026. Refuses source drift.
-- Run after core.sql, bridge.sql, extra.sql and reporting.sql on isolated copy.
begin;

DO $patch$
declare d text:=pg_get_functiondef('public.bb_stock_save_warehouse_out_internal(jsonb,text)'::regprocedure); old_d text;
begin
 if md5(d)<>'44c3da4a7bb4e293aef08f1075bae29c' then raise exception 'Legacy definition changed: public.bb_stock_save_warehouse_out_internal(jsonb,text)'; end if;
 old_d:=d;
 d:=replace(d,$old$  v_expense_total numeric := 0;$old$,$new$  v_expense_total numeric := 0;
  v_inventory_v2 boolean := (select enabled from bb_inventory_v2.control where singleton);$new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_stock_save_warehouse_out_internal(jsonb,text)';end if;
 old_d:=d;
 d:=replace(d,$old$if coalesce(v_purchase_cost,0)<=0 then$old$,$new$if not v_inventory_v2 and coalesce(v_purchase_cost,0)<=0 then$new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_stock_save_warehouse_out_internal(jsonb,text)';end if;
 old_d:=d;
 d:=replace(d,$old$  if p_type='STAFF_ALLOWANCE'
     and v_expense_total>0.000001$old$,$new$  if p_type='STAFF_ALLOWANCE' and v_inventory_v2 then
    v_expense_total:=bb_inventory_v2.post_allowance(v_movement_id,v_items,auth.uid());
    v_expense_total:=round(v_expense_total,2);
  end if;

  if p_type='STAFF_ALLOWANCE'
     and v_expense_total>0.000001$new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_stock_save_warehouse_out_internal(jsonb,text)';end if;
 old_d:=d;
 d:=replace(d,$old$'Auto-created from Stock Staff Allowance. Purchased stock only; Zero-Cost stock excluded.'$old$,$new$case when v_inventory_v2 then 'Auto-created from Stock Staff Allowance. Unified inventory carrying cost.' else 'Auto-created from Stock Staff Allowance. Purchased stock only; Zero-Cost stock excluded.' end$new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_stock_save_warehouse_out_internal(jsonb,text)';end if;
 old_d:=d;
 d:=replace(d,$old$  v_revision:=public.bb_stock_touch_revision_internal();$old$,$new$  if p_type='STAFF_ALLOWANCE' and v_inventory_v2 then
    perform bb_inventory_v2.verify_allowance(v_movement_id,v_expense_id);
  end if;
  v_revision:=public.bb_stock_touch_revision_internal();$new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_stock_save_warehouse_out_internal(jsonb,text)';end if;
 old_d:=d;
 d:=replace(d,$old$'inventoryAllocationRule',case when p_type='STAFF_ALLOWANCE'$old$,$new$'inventoryCostVersion',case when v_inventory_v2 then 2 else 1 end,
      'inventoryAllocationRule',case when p_type='STAFF_ALLOWANCE' and v_inventory_v2 then 'UNIFIED' when p_type='STAFF_ALLOWANCE'$new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_stock_save_warehouse_out_internal(jsonb,text)';end if;
 old_d:=d;
 d:=replace(d,$old$when v_expense_total>0.000001
                    then 'Staff Allowance saved. Purchased stock cost was recorded as Staff Allowance Expense.'$old$,$new$when v_inventory_v2 and v_expense_total>0.000001 then 'Staff Allowance saved. Inventory carrying cost recorded as expense.'
                  when v_inventory_v2 then 'Staff Allowance saved. No monetary expense required.'
                  when v_expense_total>0.000001
                    then 'Staff Allowance saved. Purchased stock cost was recorded as Staff Allowance Expense.'$new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_stock_save_warehouse_out_internal(jsonb,text)';end if;
 execute d;
end $patch$;

DO $patch$
declare d text:=pg_get_functiondef('public.bb_flow_context(text)'::regprocedure); old_d text;
begin
 if md5(d)<>'f0940cef5c88b62cae46021cf4cbf2c4' then raise exception 'Legacy definition changed: public.bb_flow_context(text)'; end if;
 old_d:=d;
 d:=replace(d,$old$ select coalesce(jsonb_object_agg(product_code,dates),'{}') into opts from ($old$,$new$ if (select enabled from bb_inventory_v2.control where singleton) then
   select coalesce(jsonb_object_agg(z.product_code,z.dates),'{}') into opts from (
     select l.product_code,jsonb_agg(coalesce(nullif(l.expiry_key,'infinity'::date)::text,'unknown') order by l.expiry_key) dates from (
       select distinct v.product_code,v.expiry_key from bb_inventory_v2.lot v where v.scope_key=p_source and v.qty>0
     ) l group by l.product_code
   ) z;
 else
 select coalesce(jsonb_object_agg(product_code,dates),'{}') into opts from ($new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_flow_context(text)';end if;
 old_d:=d;
 d:=replace(d,$old$ ) z group by product_code) j;
 end if;$old$,$new$ ) z group by product_code) j;
 end if;
 end if;$new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_flow_context(text)';end if;
 old_d:=d;
 d:=replace(d,$old$'dates',opts);$old$,$new$'dates',opts,'inventoryCostVersion',case when (select enabled from bb_inventory_v2.control where singleton) then 2 else 1 end);$new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_flow_context(text)';end if;
 execute d;
end $patch$;

DO $patch$
declare d text:=pg_get_functiondef('public.bb_flow_plan_lots(text)'::regprocedure); old_d text;
begin
 if md5(d)<>'7240a88ce19c3ac832de9ed6102382f6' then raise exception 'Legacy definition changed: public.bb_flow_plan_lots(text)'; end if;
 old_d:=d;
 d:=replace(d,$old$ elsif left(p_source,2)='W:' then loc:=substr(p_source,3);end if;$old$,$new$ elsif left(p_source,2)='W:' then loc:=substr(p_source,3);
 elsif left(p_source,2)='D:' and p_source not like 'D:HELD:%' and (select enabled from bb_inventory_v2.control where singleton) then loc:=substr(p_source,3);end if;$new$);
 if d=old_d then raise exception 'Patch anchor missing: damaged scope authorization';end if;
 old_d:=d;
 d:=replace(d,$old$ with live as ($old$,$new$ if (select enabled from bb_inventory_v2.control where singleton) then
   return bb_inventory_v2.scope_plan(p_source);
 end if;
 with live as ($new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_flow_plan_lots(text)';end if;
 execute d;
end $patch$;

DO $patch$
declare d text:=pg_get_functiondef('public.bb_flow_save(jsonb)'::regprocedure); old_d text;
begin
 if md5(d)<>'931227453f3b4b2f86fb645cc21b3a16' then raise exception 'Legacy definition changed: public.bb_flow_save(jsonb)'; end if;
 old_d:=d;
 d:=replace(d,$old$ perform pg_advisory_xact_lock(hashtext('bb_flow_post_v1'));$old$,$new$ perform pg_advisory_xact_lock(hashtext('bb_flow_post_v1'));
 if (select enabled from bb_inventory_v2.control where singleton) and t='STOCK_DAMAGE' and p_payload->>'damageSource'='BATCH'
  and coalesce(p_payload->>'damageEntry','')<>'manual' then
   return public.bb_stock_receive_reported_batch_damage(p_payload);
 end if;$new$);
 if d=old_d then raise exception 'Reported damage receipt route anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$ if v_src is not null then ctx:=public.bb_flow_context(v_src);end if;$old$,$new$ if v_src is not null then ctx:=public.bb_flow_context(v_src);end if;
 if (select enabled from bb_inventory_v2.control where singleton) and v_src is not null and
  (t in ('BATCH_STOCK','BATCH_TRANSFER','BACK_SALE','STAFF_ALLOWANCE') or (t='STOCK_DAMAGE' and p_payload->>'damageSource'='WAREHOUSE')) then
   p_payload:=bb_inventory_v2.unified_flow_payload(p_payload,v_src);
 end if;$new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_flow_save(jsonb) unified payload';end if;
 old_d:=d;
 d:=replace(d,$old$ if v_src is not null and t not in ('BACK_SALE') and not manual and exists ($old$,$new$ if not (select enabled from bb_inventory_v2.control where singleton) and v_src is not null and t not in ('BACK_SALE') and not manual and exists ($new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_flow_save(jsonb)';end if;
 old_d:=d;
 d:=replace(d,$old$where a.movement_id=m and a.product_code=z.product_code and t<>'PURCHASE';$old$,$new$where a.movement_id=m and a.product_code=z.product_code and t<>'PURCHASE' and not (t in ('STAFF_ALLOWANCE','DAMAGE_CLEAR','DAMAGE_EXCHANGE_RECEIVE') and (select enabled from bb_inventory_v2.control where singleton));$new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_flow_save(jsonb)';end if;
 old_d:=d;
 d:=replace(d,$old$ x jsonb; part jsonb; code text; total numeric; dt date; n int:=0; note_in text:=$old$,$new$ flow_fingerprint text:=md5(p_payload::text);
 x jsonb; part jsonb; code text; total numeric; dt date; n int:=0; note_in text:=$new$);
 if d=old_d then raise exception 'Flow fingerprint declaration anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$ if prev.created_by is distinct from auth.uid() then raise exception 'Request identity mismatch';end if;$old$,$new$ if prev.created_by is distinct from auth.uid() then raise exception 'Request identity mismatch';end if;
 if (select enabled from bb_inventory_v2.control where singleton) and t in ('DAMAGE_CLEAR','DAMAGE_EXCHANGE_RECEIVE','CUSTOMER_BORROW','CUSTOMER_BORROW_CLEAR') and prev.response_payload->>'flowRequestFingerprint' is distinct from flow_fingerprint then raise exception 'Flow request ID reused with different data';end if;$new$);
 if d=old_d then raise exception 'Flow fingerprint retry anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$ p_payload:=p_payload||jsonb_build_object('inventoryControllerStaffId',ctx->>'staffId','inventoryControllerName',ctx->>'staffName');$old$,$new$ p_payload:=p_payload||jsonb_build_object('inventoryControllerStaffId',ctx->>'staffId','inventoryControllerName',ctx->>'staffName');
 if (select enabled from bb_inventory_v2.control where singleton) and t in ('DAMAGE_CLEAR','DAMAGE_EXCHANGE_RECEIVE') then
  wh:=coalesce(nullif(p_payload->>'warehouseLocationCode',''),nullif(p_payload->>'locationCode',''),'PP-01');
  if nullif(p_payload->>'locationCode','') is not null and p_payload->>'locationCode'<>wh then raise exception 'Conflicting warehouse locations';end if;
  p_payload:=p_payload||jsonb_build_object('locationCode',wh,'warehouseLocationCode',wh);
 end if;$new$);
 if d=old_d then raise exception 'Flow warehouse route anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$ code:=case when t='DAMAGE_EXCHANGE_RECEIVE' then coalesce(nullif(x->>'replacementProductCode',''),x->>'productCode') else x->>'productCode' end;$old$,$new$ code:=case when t='DAMAGE_EXCHANGE_RECEIVE' then coalesce(nullif(x->>'replacementProductCode',''),x->>'productCode') else x->>'productCode' end;
 if t='DAMAGE_EXCHANGE_RECEIVE' and (select enabled from bb_inventory_v2.control where singleton) then
  select coalesce(nullif(x->>'replacementProductCode',''),i.product_code) into code from public.stock_damage_exchange_items i where i.exchange_item_id=(x->>'exchangeItemId')::bigint;
  if code is null then raise exception 'Exchange item not found';end if;
 end if;$new$);
 if d=old_d then raise exception 'Flow replacement SKU anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$ r:=r||jsonb_build_object('flowDocument',doc,'flowLines',p_payload->'items');$old$,$new$ r:=r||jsonb_build_object('flowDocument',doc,'flowLines',p_payload->'items');
 if (select enabled from bb_inventory_v2.control where singleton) and t in ('DAMAGE_CLEAR','DAMAGE_EXCHANGE_RECEIVE') then
  r:=r||jsonb_build_object('flowRequestFingerprint',flow_fingerprint);
 end if;$new$);
 if d=old_d then raise exception 'Flow request persist anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$ if t in ('CUSTOMER_BORROW','CUSTOMER_BORROW_CLEAR') then return public.bb_stock_save_movement(p_payload); end if;$old$,$new$ if t in ('CUSTOMER_BORROW','CUSTOMER_BORROW_CLEAR') then
  r:=public.bb_stock_save_movement(p_payload);
  if (select enabled from bb_inventory_v2.control where singleton) then
   r:=r||jsonb_build_object('flowRequestFingerprint',flow_fingerprint);
   update public.stock_movement_requests set response_payload=r where request_id=rid and movement_id=r->>'movementId';
  end if;
  return r;
 end if;$new$);
 if d=old_d then raise exception 'Flow borrowing route anchor missing';end if;
 execute d;
end $patch$;

commit;
