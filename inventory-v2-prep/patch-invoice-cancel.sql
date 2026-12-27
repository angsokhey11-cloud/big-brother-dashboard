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
 execute d;
end $patch$;
commit;
