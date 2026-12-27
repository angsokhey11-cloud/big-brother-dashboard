-- Exact-source patches. Existing cancel preview, token, stock, wallet, cash,
-- permission and archive checks remain authoritative; only V2 adds a guard
-- against retroactive revenue deletion and posts the inverse before archive.
begin;
do $patch$
declare d text:=pg_get_functiondef('private.bb_invoice_cancel_impact_v1(text)'::regprocedure); p text;
begin
 if md5(d)<>'9faeacc9354a92540dcdc0cd6acbe7f4' then raise exception 'Invoice cancellation preview source changed';end if;
 p:=d;
 d:=replace(d,$old$  if not found then raise exception 'Invoice ID not found'; end if;$old$,$new$  if not found then raise exception 'Invoice ID not found'; end if;
  if exists(select 1 from bb_inventory_v2.control c where c.enabled and
     (i.invoice_date is distinct from (now() at time zone 'Asia/Phnom_Penh')::date
      or i.invoice_date<c.cutover or i.invoice_date<=c.locked_through)) then
    v_issues:=array_append(v_issues,'Use the dated invoice reversal workflow for historical invoices; posted revenue and COGS are retained.');
  end if;$new$);
 if d=p then raise exception 'Invoice cancellation preview guard anchor missing';end if;
 p:=d;
 -- Preserve the WHERE keyword when the original predicate has an additional condition.
 d:=replace(d,'from public.stock_activity a where a.movement_id=s.stock_movement_id and','from bb_inventory_v2.active_sale_rows(s.stock_movement_id) a where');
 d:=replace(d,'from public.stock_activity a where a.movement_id=s.stock_movement_id','from bb_inventory_v2.active_sale_rows(s.stock_movement_id) a');
 if d=p then raise exception 'Cancellation preview active source anchor missing';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_sales_history_cancel_invoice_v1(text,text,text,text)'::regprocedure); p text;
begin
 if md5(d)<>'c27bbf37ff80ef0a9744b25d6fdaa139' then raise exception 'Invoice cancellation source changed';end if;
 p:=d;
 d:=replace(d,$old$  if not public.bb_has_location_access(i.location_code) then raise exception 'Invoice location access denied'; end if;$old$,$new$  if not public.bb_has_location_access(i.location_code) then raise exception 'Invoice location access denied'; end if;
  if exists(select 1 from bb_inventory_v2.control c where c.enabled and
     (i.invoice_date is distinct from (now() at time zone 'Asia/Phnom_Penh')::date
      or i.invoice_date<c.cutover or i.invoice_date<=c.locked_through)) then
    raise exception 'Historical invoice requires a dated reversal, not cancellation';
  end if;$new$);
 if d=p then raise exception 'Invoice cancellation guard anchor missing';end if;
 p:=d;
 d:=replace(d,$old$  delete from public.payments where invoice_id=i.invoice_id;$old$,$new$  perform bb_inventory_v2.flush_invoice_cancellation(i.invoice_id,v_new_move);
  delete from public.payments where invoice_id=i.invoice_id;$new$);
 if d=p then raise exception 'Invoice cancellation archive anchor missing';end if;
 p:=d;
 d:=replace(d,$old$    'stockMovements',(select coalesce(jsonb_agg(to_jsonb(x) order by x.transaction_id),'[]'::jsonb) from public.stock_activity x where x.movement_id=s.stock_movement_id),$old$,$new$    'stockMovements',(select coalesce(jsonb_agg(to_jsonb(x) order by x.transaction_id),'[]'::jsonb) from public.stock_activity x where x.movement_id=s.stock_movement_id),
    'invoiceStockCorrections',(select coalesce(jsonb_agg(jsonb_build_object('posting',to_jsonb(ep),'movement',to_jsonb(correction_row)) order by ep.transaction_id),'[]'::jsonb)
      from bb_inventory_v2.invoice_edit_post ep join public.stock_activity correction_row using(transaction_id) where ep.invoice_id=i.invoice_id),$new$);
 if d=p then raise exception 'Cancellation correction archive anchor missing';end if;
 p:=d;
 d:=replace(d,'select count(*),coalesce(sum(x.qty),0) into v_original_count,v_qty from public.stock_activity x where x.movement_id=s.stock_movement_id;',
 'select count(*),coalesce(sum(x.qty),0) into v_original_count,v_qty from bb_inventory_v2.active_sale_rows(s.stock_movement_id) x;');
 d:=replace(d,'for a in select * from public.stock_activity x where x.movement_id=s.stock_movement_id order by x.transaction_id',
 'for a in select * from bb_inventory_v2.active_sale_rows(s.stock_movement_id) x order by x.transaction_id');
 d:=replace(d,'from public.stock_activity where movement_id=s.stock_movement_id group by','from bb_inventory_v2.active_sale_rows(s.stock_movement_id) group by');
 if d=p then raise exception 'Cancellation active sale rows missing';end if;
 p:=d;
 d:=replace(d,$old$  update public.stock_activity set movement_type='CANCELLED_SALE'
  where movement_id=s.stock_movement_id and movement_type in ('BATCH_SALE','DIRECT_SALE');
  get diagnostics v_count=row_count;
  if v_count<>v_original_count then raise exception 'Original movement reclassification count mismatch'; end if;$old$,$new$  if not (select enabled from bb_inventory_v2.control where singleton)
     or not exists(select 1 from bb_inventory_v2.invoice_edit_post where invoice_id=i.invoice_id) then
    update public.stock_activity set movement_type='CANCELLED_SALE'
    where movement_id=s.stock_movement_id and movement_type in ('BATCH_SALE','DIRECT_SALE');
    get diagnostics v_count=row_count;
    if v_count<>v_original_count then raise exception 'Original movement reclassification count mismatch'; end if;
  end if;$new$);
 if d=p then raise exception 'Cancellation reclassification anchor missing';end if;
 execute d;
end $patch$;
commit;
