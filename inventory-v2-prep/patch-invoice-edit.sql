-- Candidate only. No stock history rewritten, no bypass of outer wallet RPCs.
-- The quantity-changing path remains explicitly gated until a compensating
-- legacy stock/cancellation adapter is integrated and fully validated.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_sales_history_update_invoice_core_access_v1(jsonb)'::regprocedure); p text;
begin
 if md5(d)<>'b9298cd9c9ec878ee13a632ae88cb452' then raise exception 'Invoice edit source changed';end if;
 p:=d;
 d:=replace(d,$old$  if v_stock_rebuild then
    perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));$old$,$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    if v_stock_rebuild then
      raise exception 'Quantity/product corrections require the unified compensating invoice editor';
    end if;
    if v_invoice_date is distinct from v_invoice.invoice_date or v_location_code is distinct from v_invoice.location_code then
      raise exception 'Posted invoice date/location require an audited accounting or routing correction';
    end if;
    if (v_identity_or_financial_change or exists(
       select 1 from jsonb_array_elements(v_norm_items) n
       join public.invoice_lines il on il.line_id=n->>'lineId' and il.invoice_id=v_invoice.invoice_id
       where il.unit_price is distinct from (n->>'unitPrice')::numeric
    )) and exists(select 1 from bb_inventory_v2.control c
       where c.singleton and (v_invoice.invoice_date<c.cutover or v_invoice.invoice_date<=c.locked_through)) then
      raise exception 'Closed historical invoice accounting is protected';
    end if;
  end if;
  if v_stock_rebuild then
    perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));$new$);
 if d=p then raise exception 'Invoice edit protection anchor missing';end if;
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
commit;
