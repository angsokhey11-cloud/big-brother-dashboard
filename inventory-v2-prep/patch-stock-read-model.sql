-- Apply only in isolated schema after stock-read-model.sql. Fail on source drift.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_report_fast()'::regprocedure); old_d text;
begin
 if md5(d)<>'4bb1aa33bf2cab4f18e13fb1209fa2fb' then raise exception 'Live Stock definition changed';end if;
 old_d:=d;
 d:=replace(d,'  v_revision :=',$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    if auth.uid() is null then raise exception 'Stock Report access denied';end if;
    return bb_inventory_v2.live_stock_payload((select revision::text from public.stock_cutover_state where state_id='MAIN'));
  end if;
  v_revision :=$new$);
 if d=old_d then raise exception 'Live Stock V2 anchor missing';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_adjustment_snapshot(text)'::regprocedure); old_d text;
begin
 if md5(d)<>'7f67987dc1f7b0d57457b764239bb1e4' then raise exception 'Stock Adjustment snapshot changed';end if;
 old_d:=d;
 d:=replace(d,$old$  where lower(coalesce(s.status,'active'))='active';$old$,$new$  where lower(coalesce(s.status,'active'))='active' and (not (select enabled from bb_inventory_v2.control where singleton) or s.staff_id=public.bb_actor_staff_id());$new$);
 if d=old_d then raise exception 'Stock Adjustment actor anchor missing';end if;
 d:=replace(d,$old$  with product_balances as ($old$,$new$  if (select enabled from bb_inventory_v2.control where singleton) then
   if auth.uid() is null then raise exception 'Stock Management access denied';end if;
   v_products:=bb_inventory_v2.adjustment_products(v_location_code);
  else
  with product_balances as ($new$);
 d:=replace(d,$old$  from product_balances b;$old$,$new$  from product_balances b;
  end if;$new$);
 d:=replace(d,$old$where upper(coalesce(a.movement_type,''))='STOCK_ADJUSTMENT'$old$,$new$where upper(coalesce(a.movement_type,''))='STOCK_ADJUSTMENT'
     and (not (select enabled from bb_inventory_v2.control where singleton) or public.bb_has_location_access(a.location_code))$new$);
 d:=replace(d,$old$    'success',true,$old$,$new$    'success',true,'inventoryCostVersion',case when (select enabled from bb_inventory_v2.control where singleton) then 2 else 1 end,
    'canAdjustExpiry',(select enabled from bb_inventory_v2.control where singleton) and public.bb_is_admin() and public.bb_stock_keyin_route_access('create'),$new$);
 if d=old_d or position('v_products:=bb_inventory_v2.adjustment_products' in d)=0 then raise exception 'Stock Adjustment snapshot anchor missing';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_batch_report(text,boolean)'::regprocedure); old_d text;
begin
 if md5(d)<>'d0b7caae3577724f922b3f8493c820fc' then raise exception 'Batch Stock report changed';end if;
 old_d:=d;
 d:=replace(d,$old$    return jsonb_build_object('success',true,'version','BATCH-V2'$old$,$new$    if (select enabled from bb_inventory_v2.control where singleton) then
      if auth.uid() is null then raise exception 'Stock Batch Report access denied';end if;
      v_batch:=bb_inventory_v2.batch_detail(v_batch);
    end if;
    return jsonb_build_object('success',true,'version','BATCH-V2'$new$);
 if d=old_d then raise exception 'Batch detail anchor missing';end if;
 execute d;
end $patch$;
commit;
