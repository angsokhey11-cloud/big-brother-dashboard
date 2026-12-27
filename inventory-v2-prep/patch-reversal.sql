-- Development-only exact-source lease. Retain existing authorization,
-- open/closed routing, financial writes, approved audit, and V1 behavior.
begin;
do $patch$
declare sig text; digest text; d text;p text;
begin
 for sig,digest in values ('public.bb_invoice_reversal_save_by_id_v2(jsonb)','fd03e3c3a2288a5fed4484c2226f9f4d'),('public.bb_invoice_reversal_postclose_save_v1(jsonb)','eec0bec280e5f9fcfdb5d15c6cab8800') loop
  d:=pg_get_functiondef(sig::regprocedure);if md5(d)<>digest then raise exception 'Reversal source changed: %',sig;end if;
  d:=replace(d,E'\r\n',E'\n');p:=d;
  d:=replace(d,$old$      'You do not have access to this invoice location';

  end if;$old$,$new$      'You do not have access to this invoice location';

  end if;
  if (select enabled from bb_inventory_v2.control where singleton) then
   if v_return_date<v_invoice.invoice_date or v_return_date>(now() at time zone 'Asia/Phnom_Penh')::date
     or exists(select from bb_inventory_v2.control c where v_return_date<c.cutover or v_return_date<=c.locked_through)
   then raise exception 'Return date must be within the open accounting period, on or after the invoice and not in the future';end if;
   perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
   perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||x.product_code,0)) from
     (select distinct a.product_code from public.sales_stock_sync sy join public.stock_activity a on a.movement_id=sy.stock_movement_id where sy.invoice_id=v_invoice.invoice_id order by 1) x;
  end if;$new$);
  if d=p then raise exception 'Reversal date guard anchor missing: %',sig;end if;
  p:=d; d:=replace(d,$old$    if v_invoice.batch_id is null then


      if$old$,$new$    if (select enabled from bb_inventory_v2.control where singleton) then
      v_alloc_norm:=bb_inventory_v2.return_plan(v_line,v_qty,v_item->'returnProducts');
    elsif v_invoice.batch_id is null then


      if$new$);
  if d=p then raise exception 'Reversal plan anchor missing: %',sig;end if;
  execute d;
 end loop;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_batch_return_allocate_internal()'::regprocedure);p text;
begin
 if md5(d)<>'30ebd17bd004a2c186b50dbcb95722a9' then raise exception 'Batch return allocation source changed';end if;
 p:=d;
 d:=replace(d,$old$  if upper(coalesce(v_line.entry_type,'EXACT'))='EXACT' then$old$,$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    -- The authorized V2 RPC has derived and validated the allocation.
    -- Re-derive it in this BEFORE trigger to keep every Batch entry point honest.
    new.stock_allocation_json:=bb_inventory_v2.return_plan(v_line,new.qty,new.stock_allocation_json);
    return new;
  end if;
  if upper(coalesce(v_line.entry_type,'EXACT'))='EXACT' then$new$);
 if d=p then raise exception 'Batch return plan anchor missing';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_invoice_reversal_detail_by_id_v2(text)'::regprocedure);p text;
begin
 if md5(d)<>'85e452f9776dbf3cf395a82f221cbb9b' then raise exception 'Reversal detail source changed';end if;
 d:=replace(d,E'\r\n',E'\n');p:=d;
 d:=replace(d,$old$            il.stock_allocation_json

        )$old$,$new$            il.stock_allocation_json

        ) || case when (select enabled from bb_inventory_v2.control where singleton) then
          bb_inventory_v2.return_detail(il.line_id,greatest(il.qty-coalesce(rt.returned_qty,0),0)) else '{}'::jsonb end$new$);
 if d=p then raise exception 'Reversal detail plan anchor missing';end if;
 execute d;
end $patch$;
-- Post-close physical writer must identify the immutable invoice, not an
-- editable printed number/customer. Genuine zero carrying cost is valid.
do $patch$
declare d text:=pg_get_functiondef('public.bb_postclose_reversal_stock_v1()'::regprocedure);p text;
begin
 if md5(d)<>'8bd570a0d913c6846772aa1596ec15ec' then raise exception 'Postclose stock source changed';end if;
 p:=d;
 d:=replace(d,$old$    AND sa.related_invoice_no=v_invoice.invoice_no
    AND sa.customer_id IS NOT DISTINCT FROM v_invoice.customer_id$old$,$new$    AND (
      (not (select enabled from bb_inventory_v2.control where singleton) AND sa.related_invoice_no=v_invoice.invoice_no
       AND sa.customer_id IS NOT DISTINCT FROM v_invoice.customer_id)
      OR ((select enabled from bb_inventory_v2.control where singleton) AND EXISTS(
        select from public.sales_stock_sync sy where sy.invoice_id=v_invoice.invoice_id and sy.stock_movement_id=sa.movement_id)))$new$);
 if d=p then raise exception 'Postclose immutable source anchor missing';end if;
 p:=d;
 d:=replace(d,$old$IF v_purchased>0 AND (v_sale_p<=0 OR v_sale_p_value<=0) THEN$old$,$new$IF v_purchased>0 AND (v_sale_p<=0 OR (v_sale_p_value<=0 AND NOT (select enabled from bb_inventory_v2.control where singleton))) THEN$new$);
 if d=p then raise exception 'Postclose zero value anchor missing';end if;
 execute d;
end $patch$;
-- Deprecated printed-number writers cannot bypass ID/provenance policy.
do $patch$
declare sig text; digest text;d text;p text;
begin
 for sig,digest in values ('public.bb_invoice_reversal_save(jsonb)','c0815c65f4bb028ac04c4688e2f4fc2c'),('public.bb_invoice_reversal_save_v2(jsonb)','c2e01d1c6c269f88999a8379014132a9') loop
  d:=pg_get_functiondef(sig::regprocedure);if md5(d)<>digest then raise exception 'Old reversal source changed: %',sig;end if;
  d:=replace(d,E'\r\n',E'\n');p:=d;
  d:=replace(d,E'\nbegin\n',E'\nbegin\n  if (select enabled from bb_inventory_v2.control where singleton) then raise exception ''Inventory V2 requires the ID-based Invoice Reversal workflow; update your application'';end if;\n');
  if d=p then raise exception 'Old reversal guard anchor missing: %',sig;end if;
  execute d;
 end loop;
end $patch$;
commit;
