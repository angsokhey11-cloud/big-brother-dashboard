-- Candidate only. No stock history rewritten, no bypass of outer wallet RPCs.
-- Install after invoice-edit-adapter.sql and invoice-delta-plan.sql.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_sales_history_update_invoice_core_access_v1(jsonb)'::regprocedure); p text;
begin
 if md5(d)<>'b9298cd9c9ec878ee13a632ae88cb452' then raise exception 'Invoice edit source changed';end if;
 p:=d;
 d:=replace(d,$old$  v_stock_rebuild boolean := false;$old$,$new$  v_stock_rebuild boolean := false;
  v_v2_edit boolean:=false; v_v2_alloc jsonb:='{}'; v_v2_invoice public.invoices%rowtype;$new$);
 if d=p then raise exception 'Invoice edit declarations missing';end if;
 p:=d;
 d:=replace(d,$old$    v_line_id:=trim(coalesce(v_item->>'lineId',''));

    if v_line_id='' then$old$,$new$    v_line_id:=trim(coalesce(v_item->>'lineId',''));
    if (select enabled from bb_inventory_v2.control where singleton)
       and v_line_id<>'' and nullif(v_item->>'productCode','') is not null
       and exists(select 1 from public.invoice_lines il where il.invoice_id=v_invoice.invoice_id
       and il.line_id=v_line_id and il.entry_type='EXACT' and il.product_code is distinct from v_item->>'productCode') then
      if v_line_id=any(v_seen) then raise exception 'Invoice line % is duplicated in the edit payload',v_line_id;end if;
      v_seen:=array_append(v_seen,v_line_id);
      v_line_id:='';
    end if;

    if v_line_id='' then$new$);
 if d=p then raise exception 'Invoice product replacement anchor missing';end if;
 p:=d;
 d:=replace(d,$old$  if v_stock_rebuild then
    perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));$old$,$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    if v_invoice_date is distinct from v_invoice.invoice_date or v_location_code is distinct from v_invoice.location_code then
      raise exception 'Posted invoice date/location require an audited accounting or routing correction';
    end if;
    if (v_stock_rebuild or v_identity_or_financial_change
       or v_currency is distinct from v_invoice.currency
       or v_exchange_rate is distinct from v_invoice.exchange_rate
       or v_discount is distinct from v_invoice.discount
       or v_subtotal is distinct from v_invoice.subtotal
       or v_staff_id is distinct from v_invoice.salesperson_staff_id
       or exists(
       select 1 from jsonb_array_elements(v_norm_items) n
       join public.invoice_lines il on il.line_id=n->>'lineId' and il.invoice_id=v_invoice.invoice_id
       where il.unit_price is distinct from (n->>'unitPrice')::numeric
    )) and exists(select 1 from bb_inventory_v2.control c
       where c.singleton and (v_invoice.invoice_date<c.cutover or v_invoice.invoice_date<=c.locked_through)) then
      raise exception 'Closed historical invoice accounting is protected';
    end if;
    if v_stock_rebuild then
      v_v2_edit:=true;
      v_v2_invoice:=v_invoice;
      v_v2_invoice.salesperson_staff_id:=v_staff_id;
      v_v2_invoice.salesperson_name_snapshot:=v_staff_name;
      v_v2_alloc:=bb_inventory_v2.correct_invoice_stock(v_v2_invoice,v_norm_items,v_new_invoice_no,v_customer_id,v_customer_name);
    end if;
  end if;
  if v_stock_rebuild and not v_v2_edit then
    perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));$new$);
 if d=p then raise exception 'Invoice edit protection anchor missing';end if;
 p:=d;
 d:=replace(d,$old$  if v_stock_rebuild then
    for v_norm in$old$,$new$  if v_v2_edit then
    perform bb_inventory_v2.write_invoice_edit_lines(v_invoice.invoice_id,v_new_invoice_no,v_norm_items,v_v2_alloc);
  elsif v_stock_rebuild then
    for v_norm in$new$);
 if d=p then raise exception 'Invoice delta line writer anchor missing';end if;
 p:=d;
 d:=replace(d,$old$  if v_stock_rebuild and v_invoice.batch_id is not null then$old$,$new$  if v_stock_rebuild and not v_v2_edit and v_invoice.batch_id is not null then$new$);
 if d=p then raise exception 'Invoice delta batch finalizer anchor missing';end if;
 p:=d;
 d:=replace(d,$old$  if v_stock_movement_id is not null then
    update public.stock_activity a$old$,$new$  if v_stock_movement_id is not null and not (select enabled from bb_inventory_v2.control where singleton) then
    update public.stock_activity a$new$);
 if d=p then raise exception 'Original invoice movement metadata anchor missing';end if;
 p:=d;
 d:=replace(d,$old$  /* Reversal stock rows use return IDs, so update them without relying on
     Invoice No. uniqueness. */
  update public.stock_activity a$old$,$new$  /* Reversal stock rows use return IDs, so update them without relying on
     Invoice No. uniqueness. Historical V2 journal rows are immutable. */
  if not (select enabled from bb_inventory_v2.control where singleton) then
  update public.stock_activity a$new$);
 if d=p then raise exception 'Original reversal metadata anchor missing';end if;
 p:=d;
 d:=replace(d,$old$        or
        a.client_request_id like ('DIRECT-RETURN:'||sr.return_id||':%')
      )
  );$old$,$new$        or
        a.client_request_id like ('DIRECT-RETURN:'||sr.return_id||':%')
      )
  );
  end if;$new$);
 if d=p then raise exception 'Original reversal metadata closing anchor missing';end if;
 execute d;
end $patch$;
do $patch$
declare d text; p text; sig text; expected text;
begin
 for sig,expected in select * from (values
 ('public.bb_stock_invoice_line_after_insert()','d939b59cd44810ec5f65c03e0a83b45d'),
 ('public.bb_stock_invoice_line_source_aware_after_insert()','a2d90851a7b2d858a6300056b54a2726')) x(sig,expected)
 loop
  d:=pg_get_functiondef(sig::regprocedure);
  if md5(d)<>expected then raise exception 'Invoice trigger source changed: %',sig;end if;
  d:=replace(d,E'\r\n',E'\n');p:=d;
  d:=replace(d,E'\nbegin\n',$new$
begin
  if (select enabled from bb_inventory_v2.control where singleton)
    and exists(select 1 from bb_inventory_v2.invoice_edit_insert_context c
       where c.tx=txid_current() and c.invoice_id=new.invoice_id and c.line_id=new.line_id) then
    return new;
  end if;
$new$);
  if d=p then raise exception 'Invoice correction trigger anchor missing: %',sig;end if;
  execute d;
 end loop;
end $patch$;
commit;
