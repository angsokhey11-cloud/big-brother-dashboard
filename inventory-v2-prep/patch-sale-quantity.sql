-- Candidate-only: the authorized sale core assigns internal compatibility
-- buckets, while canonical FEFO and moving average remain authoritative.
begin;
create function bb_inventory_v2.sale_technical_allocation(p_code text,p_batch text,p_qty numeric)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare p numeric;z numeric; use_z numeric; result jsonb:='[]';
begin
 if auth.uid() is null or not public.bb_is_active_user() or p_qty<=0 or p_qty<>round(p_qty,4) or p_qty>=1e14 then raise exception 'Invalid sale quantity';end if;
 if exists(select from public.products where product_code=p_code and (upper(coalesce(item_type,'PRODUCT'))='SERVICE' or not coalesce(track_stock,true))) then return null;end if;
 if not public.bb_stock_ready_internal() then raise exception 'Stock movement system is not ready';end if;
 if p_batch is null then
  p:=public.bb_stock_warehouse_purchased_qty_internal(p_code);z:=public.bb_stock_warehouse_zero_cost_qty_internal(p_code);
 else
  select purchased_pending_qty_snapshot,zero_cost_pending_qty_snapshot into p,z
  from public.stock_batch_items where batch_id=p_batch and product_code=p_code for update;
 end if;
 if coalesce(p,0)<0 or coalesce(z,0)<0 or coalesce(p,0)+coalesce(z,0)<p_qty then raise exception 'Insufficient available stock for %',p_code;end if;
 use_z:=least(coalesce(z,0),p_qty);
 if use_z>0 then result:=result||jsonb_build_array(jsonb_build_object('productCode',p_code,'source','ZERO_COST','qty',use_z));end if;
 if p_qty-use_z>0 then result:=result||jsonb_build_array(jsonb_build_object('productCode',p_code,'source','PURCHASED','qty',p_qty-use_z));end if;
 return result;
end $$;
revoke execute on function bb_inventory_v2.sale_technical_allocation(text,text,numeric) from public,anon,authenticated;
do $patch$
declare d text:=pg_get_functiondef('public.bb_sales_save_invoice_bundle_core_v1(jsonb,jsonb)'::regprocedure);p text;
begin
 if md5(d)<>'ae18d01de3b2a558bd7a9a55e7d0f890' then raise exception 'Sale core source changed';end if;
 d:=replace(d,E'\r\n',E'\n');p:=d;
 d:=replace(d,$old$  if v_invoice_no='' then raise exception 'Invoice No. is required'; end if;$old$,$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    if v_invoice_date>(now() at time zone 'Asia/Phnom_Penh')::date or exists(select from bb_inventory_v2.control c where v_invoice_date<c.cutover or v_invoice_date<=c.locked_through)
    then raise exception 'Invoice date must be within the open accounting period and not in the future';end if;
    perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
  end if;
  if v_invoice_no='' then raise exception 'Invoice No. is required'; end if;$new$);
 if d=p then raise exception 'Sale date/lock anchor missing';end if;
 p:=d;
 -- Replace only the first legacy source IF and second legacy source IF.
 p:=d;
 d:=replace(d,$old$    if

      v_batch is null$old$,$new$    if (select enabled from bb_inventory_v2.control where singleton) and v_entry='EXACT' then
      v_alloc:=bb_inventory_v2.sale_technical_allocation(trim(coalesce(v_item->>'productCode','')),v_batch,v_qty);
    elsif

      v_batch is null$new$);
 if d=p then raise exception 'Sale allocation anchor missing';end if;
 p:=d;
 d:=replace(d,$old$    if v_batch is not null and v_entry='EXACT' and v_item ? 'stockAllocations' then$old$,$new$    if not (select enabled from bb_inventory_v2.control where singleton) and v_batch is not null and v_entry='EXACT' and v_item ? 'stockAllocations' then$new$);
 if d=p then raise exception 'Batch sale allocation anchor missing';end if;
 execute d;
end $patch$;
commit;
