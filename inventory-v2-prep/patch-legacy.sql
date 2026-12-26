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
 d:=replace(d,$old$where a.movement_id=m and a.product_code=z.product_code and t<>'PURCHASE';$old$,$new$where a.movement_id=m and a.product_code=z.product_code and t<>'PURCHASE' and not (t='STAFF_ALLOWANCE' and (select enabled from bb_inventory_v2.control where singleton));$new$);
 if d=old_d then raise exception 'Patch anchor missing: public.bb_flow_save(jsonb)';end if;
 execute d;
end $patch$;

commit;
