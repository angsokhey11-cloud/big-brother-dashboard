-- A genuinely non-stock exact invoice line must be reversible financially
-- without manufacturing stock, COGS or an artificial destination. The current
-- master classification alone is insufficient if any stock issue exists.
begin;
create function bb_inventory_v2.revenue_only_return(p_line text)
returns boolean language sql stable security invoker set search_path='' as $$
 select exists(
  select from public.invoice_lines l join public.products p on p.product_code=l.product_code
  where l.line_id=p_line and upper(coalesce(l.entry_type,'EXACT'))='EXACT'
   and (upper(coalesce(p.item_type,'PRODUCT'))='SERVICE' or not coalesce(p.track_stock,true))
   and (l.stock_allocation_json is null or l.stock_allocation_json='[]'::jsonb)
   and not exists(select from public.sales_stock_sync sy join public.stock_activity a on a.movement_id=sy.stock_movement_id
     where sy.invoice_id=l.invoice_id and split_part(a.client_request_id,':',2)=l.line_id
      and a.movement_type in ('DIRECT_SALE','BATCH_SALE','CANCELLED_SALE'))
 )
$$;
revoke execute on function bb_inventory_v2.revenue_only_return(text) from public,anon,authenticated;

do $patch$
declare d text:=pg_get_functiondef('bb_inventory_v2.return_plan(public.invoice_lines,numeric,jsonb)'::regprocedure);p text;
begin
 if md5(d)<>'6e22e5b328d29c843c99c55ce72106ad' then raise exception 'V2 return planner source drift';end if;
 p:=d;
 d:=replace(d,$old$ select coalesce(sum(b.available_qty),0),count(distinct b.product_code) into remaining,cnt from bb_inventory_v2.remaining_return_parts(p_line.line_id) b;$old$,$new$ if bb_inventory_v2.revenue_only_return(p_line.line_id) then
  if p_qty>sold_remaining then raise exception 'Revenue-only reversal exceeds remaining invoice quantity';end if;
  if p_products is not null and p_products<>'[]'::jsonb then raise exception 'Revenue-only reversal cannot contain stock products';end if;
  return '[]'::jsonb;
 end if;
 select coalesce(sum(b.available_qty),0),count(distinct b.product_code) into remaining,cnt from bb_inventory_v2.remaining_return_parts(p_line.line_id) b;$new$);
 if d=p then raise exception 'Revenue-only planner anchor missing';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('bb_inventory_v2.return_detail(text,numeric)'::regprocedure);p text;
begin
 if md5(d)<>'188dcb417190366a10c167777b3e1971' then raise exception 'V2 return detail source drift';end if;
 p:=d;
 d:=replace(d,$old$ 'returnBasisReady',coalesce(sum(x.qty),0)=p_financial_remaining,$old$,$new$ 'stockTracked',not bb_inventory_v2.revenue_only_return(p_line),
 'returnBasisReady',bb_inventory_v2.revenue_only_return(p_line) or coalesce(sum(x.qty),0)=p_financial_remaining,$new$);
 if d=p then raise exception 'Revenue-only detail anchor missing';end if;
 execute d;
end $patch$;

-- Return financial SKU lines using the existing audit/reconciliation writer;
-- none of the three actual physical stock writers should post their rows.
do $patch$
declare sig text; digest text;d text;p text;
begin
 for sig,digest in values
 ('public.bb_invoice_reversal_direct_stock_v2_internal()','17757b25c78b1e2d8432da9a43dfd4eb'),
 ('public.bb_batch_return_stock_internal()','858bcd65fd777e63b93684a321670932'),
 ('public.bb_postclose_reversal_stock_v1()','9f9bbf303f7e0e4e61cdfbff6604101b') loop
  d:=pg_get_functiondef(sig::regprocedure);
  if md5(d)<>digest then raise exception 'Revenue-only stock writer source drift: %',sig;end if;
  d:=replace(d,E'\r\n',E'\n');p:=d;
  d:=regexp_replace(d,E'\n(begin|BEGIN)\n',E'\nBEGIN\n IF (select enabled from bb_inventory_v2.control where singleton) AND bb_inventory_v2.revenue_only_return(new.line_id) THEN\n  IF new.stock_allocation_json IS DISTINCT FROM ''[]''::jsonb THEN RAISE EXCEPTION ''Revenue-only return cannot post stock''; END IF;\n  RETURN new;\n END IF;\n','i');
  if d=p then raise exception 'Revenue-only stock writer anchor missing: %',sig;end if;
  execute d;
 end loop;
end $patch$;

-- For the routed RPC, a financial-only line gets an empty documented route,
-- retaining the existing permission checks and closed-batch audit.
do $patch$
declare d text:=pg_get_functiondef('public.bb_invoice_reversal_postclose_save_v1(jsonb)'::regprocedure);p text;
begin
 if md5(d)<>'616aa1b1e76a2890b8d78b3b7c7b480d' then raise exception 'Post-close revenue-only source drift';end if;
 p:=d;
 d:=replace(d,$old$    v_destinations:=v_item->'destinations';
    IF jsonb_typeof(v_destinations) IS DISTINCT FROM 'array' OR jsonb_array_length(v_destinations)=0 THEN RAISE EXCEPTION 'Select stock destination(s) for each returned product'; END IF;$old$,$new$    v_destinations:=v_item->'destinations';
    IF (select enabled from bb_inventory_v2.control where singleton) AND bb_inventory_v2.revenue_only_return(v_line.line_id) THEN
      IF v_destinations IS NOT NULL AND v_destinations<>'[]'::jsonb THEN RAISE EXCEPTION 'Revenue-only reversal has no stock destination'; END IF;
      v_destinations:='[]'::jsonb;
    ELSIF jsonb_typeof(v_destinations) IS DISTINCT FROM 'array' OR jsonb_array_length(v_destinations)=0 THEN RAISE EXCEPTION 'Select stock destination(s) for each returned product'; END IF;$new$);
 if d=p then raise exception 'Post-close revenue-only destination anchor missing';end if;
 execute d;
end $patch$;
commit;
