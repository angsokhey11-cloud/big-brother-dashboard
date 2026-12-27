-- Private compensating invoice stock correction planner. It does not write
-- financial or physical history; the full authorized writer must apply the
-- plan atomically to canonical events AND legacy counters/rows.
begin;
create function bb_inventory_v2.invoice_delta_plan(
 p_invoice text,p_line text,p_code text,p_scope text,p_old_qty numeric,p_new_qty numeric,p_day date
) returns table(kind text,qty numeric,expiry_date date,original_sale_id text,original_transaction_id text,original_bucket text)
language plpgsql security invoker set search_path='' as $$
declare c bb_inventory_v2.control%rowtype; current_qty numeric; wanted numeric; r record; take_qty numeric;
begin
 select * into strict c from bb_inventory_v2.control where singleton for share;
 if not c.enabled or p_day is null or p_day<c.cutover or (c.locked_through is not null and p_day<=c.locked_through)
  or nullif(p_invoice,'') is null or nullif(p_line,'') is null or nullif(p_code,'') is null or p_scope is null or p_scope !~ '^[WB]:.+$'
  or p_old_qty is null or p_new_qty is null or p_old_qty<0 or p_new_qty<0
  or p_old_qty<>round(p_old_qty,6) or p_new_qty<>round(p_new_qty,6)
 then raise exception 'Invalid invoice quantity correction plan';end if;
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||p_code,0));
 -- Customer returns and cancellations require the separate correction writer
 -- to reconcile financial/physical effects before a quantity edit.
 if exists(select 1 from public.sales_returns s where s.invoice_id=p_invoice and s.line_id=p_line) then
  raise exception 'Invoice line has physical return history';end if;
 if exists(select 1 from public.stock_activity a join public.sales_stock_sync sy on sy.stock_movement_id=a.movement_id
    where sy.invoice_id=p_invoice and split_part(a.client_request_id,':',2)=p_line
    and a.movement_type in ('DIRECT_SALE','BATCH_SALE','CANCELLED_SALE') and a.product_code=p_code
    and (a.movement_type='CANCELLED_SALE' or not exists(select 1 from bb_inventory_v2.bridge_row b where b.transaction_id=a.transaction_id)))
 then raise exception 'Invoice line has cancelled or unverified opening stock history';end if;
 select coalesce(sum(e.qty-coalesce((select sum(z.qty) from bb_inventory_v2.event z where z.original_sale_id=e.event_id),0)),0)
 into current_qty from public.stock_activity a join public.sales_stock_sync sy on sy.stock_movement_id=a.movement_id
 join bb_inventory_v2.bridge_row br on br.transaction_id=a.transaction_id
 join bb_inventory_v2.bridge_event bl using(bridge_key) join bb_inventory_v2.event e using(event_id)
 where sy.invoice_id=p_invoice and split_part(a.client_request_id,':',2)=p_line
 and a.movement_type in ('DIRECT_SALE','BATCH_SALE') and e.kind='SALE' and e.product_code=p_code and e.source_scope=p_scope;
 if current_qty<>p_old_qty then raise exception 'Invoice line and immutable issued stock disagree';end if;
 if p_new_qty>p_old_qty then
  return query select 'SALE'::text,p.qty,p.expiry_date,null::text,null::text,null::text
   from bb_inventory_v2.plan_issue(p_code,p_scope,p_new_qty-p_old_qty,p_day,false) p;
 elsif p_new_qty<p_old_qty then
  wanted:=p_old_qty-p_new_qty;
  -- Undo the last issue first: increasing later then reducing removes the
  -- most recent issued part, not a freshly recalculated average.
  for r in select e.event_id,e.source_expiry,a.transaction_id,a.from_bucket,
    e.qty-coalesce((select sum(z.qty) from bb_inventory_v2.event z where z.original_sale_id=e.event_id),0) available
    from public.stock_activity a join public.sales_stock_sync sy on sy.stock_movement_id=a.movement_id
    join bb_inventory_v2.bridge_row br on br.transaction_id=a.transaction_id
    join bb_inventory_v2.bridge_event bl using(bridge_key) join bb_inventory_v2.event e using(event_id)
    where sy.invoice_id=p_invoice and split_part(a.client_request_id,':',2)=p_line
    and a.movement_type in ('DIRECT_SALE','BATCH_SALE') and e.kind='SALE' and e.product_code=p_code and e.source_scope=p_scope
    order by e.posted_at desc,e.event_id desc
  loop
   exit when wanted=0;take_qty:=least(wanted,r.available);if take_qty<=0 then continue;end if;
   kind:='SALE_REVERSAL';qty:=take_qty;expiry_date:=r.source_expiry;
   original_sale_id:=r.event_id;original_transaction_id:=r.transaction_id;original_bucket:=r.from_bucket;
   return next;wanted:=wanted-take_qty;
  end loop;
  if wanted<>0 then raise exception 'Insufficient original sale basis for correction';end if;
 end if;
end $$;
revoke execute on function bb_inventory_v2.invoice_delta_plan(text,text,text,text,numeric,numeric,date) from public,anon,authenticated;
commit;
