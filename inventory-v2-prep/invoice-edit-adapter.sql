-- Candidate only. Existing authorized invoice editor owns the transaction.
begin;
create table bb_inventory_v2.invoice_edit_post(
 transaction_id text primary key references public.stock_activity(transaction_id),
 invoice_id text not null, line_id text not null, original_sale_id text,
 actor uuid not null, business_date date not null,
 event_id text unique not null references bb_inventory_v2.event
);
create index on bb_inventory_v2.invoice_edit_post(invoice_id,line_id);
create table bb_inventory_v2.invoice_edit_insert_context(
 tx bigint not null, invoice_id text not null, line_id text not null,
 primary key(tx,invoice_id,line_id)
);
alter table bb_inventory_v2.invoice_edit_post enable row level security;
alter table bb_inventory_v2.invoice_edit_insert_context enable row level security;
revoke all on bb_inventory_v2.invoice_edit_post,bb_inventory_v2.invoice_edit_insert_context from public,anon,authenticated;
create trigger immutable_invoice_edit_post before update or delete on bb_inventory_v2.invoice_edit_post
 for each row execute function bb_inventory_v2.protect_event();

-- Compatibility projection: original technical rows remain intact; only the
-- active quantity is used by cancellation and line source allocation.
create function bb_inventory_v2.active_sale_rows(p_movement text)
returns setof public.stock_activity language plpgsql stable security invoker set search_path='' as $$
declare a public.stock_activity%rowtype; q numeric; n integer;
begin
 if not (select enabled from bb_inventory_v2.control where singleton)
 or not exists(select 1 from bb_inventory_v2.invoice_edit_post ep join public.sales_stock_sync sy using(invoice_id) where sy.stock_movement_id=p_movement)
 then return query select * from public.stock_activity where movement_id=p_movement;return;end if;
 for a in select * from public.stock_activity where movement_id=p_movement
 loop
  if a.movement_type not in ('DIRECT_SALE','BATCH_SALE','CANCELLED_SALE') then raise exception 'Unexpected original invoice movement';end if;
  select count(*),coalesce(sum(e.qty-coalesce((select sum(z.qty) from bb_inventory_v2.event z join bb_inventory_v2.invoice_edit_post ep on ep.event_id=z.event_id where z.original_sale_id=e.event_id),0)),0)
  into n,q from bb_inventory_v2.bridge_row br join bb_inventory_v2.bridge_event be using(bridge_key)
   join bb_inventory_v2.event e using(event_id) where br.transaction_id=a.transaction_id and e.kind='SALE';
  if n=0 or q<0 or q>a.qty then raise exception 'Unverified adjusted sale source';end if;
  if q=0 then continue;end if;
  if q<>a.qty then
   a.line_value:=case when a.unit_cost is null then null else round(q*a.unit_cost,2) end;
   if a.purchased_qty is not null then a.purchased_qty:=round(a.purchased_qty*q/a.qty,4);end if;
  end if;
  a.qty:=q;
  return next a;
 end loop;
end $$;

create function bb_inventory_v2.apply_invoice_stock_part(
 p_invoice public.invoices,p_movement text,p_line text,p_code text,p_scope text,p_bucket text,
 p_qty numeric,p_expiry date,p_original text,p_day date,p_no text,p_customer text,p_customer_name text
) returns void language plpgsql security invoker set search_path='' as $$
declare a public.stock_activity%rowtype; e bb_inventory_v2.event%rowtype; t text; k text; m text;
 b public.stock_batches%rowtype; loc text; loc_name text; prod public.products%rowtype; sign integer; technical numeric; canonical numeric;
begin
 if auth.uid() is null or not public.bb_is_active_user() then raise exception 'Active user required';end if;
 if p_qty is null or p_qty<=0 or p_qty<>round(p_qty,4) or p_qty>=1e14 then raise exception 'Invoice correction quantity exceeds legacy posting precision';end if;
 select * into strict prod from public.products where product_code=p_code;
 if p_invoice.batch_id is null then
  if p_scope<>'W:'||public.bb_stock_default_warehouse_internal() or p_bucket not in ('WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST') then raise exception 'Invalid direct correction scope';end if;
  loc:=substr(p_scope,3);
 else
  select * into strict b from public.stock_batches where batch_id=p_invoice.batch_id for update;
  if p_scope<>'B:'||b.batch_id or p_bucket not in ('BATCH_PENDING','BATCH_ZERO_COST') then raise exception 'Invalid batch correction scope';end if;
  loc:=b.location_code;
 end if;
 if p_invoice.batch_id is null then
  technical:=public.bb_stock_warehouse_purchased_qty_internal(p_code)+public.bb_stock_warehouse_zero_cost_qty_internal(p_code);
 else
  select pending_qty_snapshot into strict technical from public.stock_batch_items where batch_id=p_invoice.batch_id and product_code=p_code;
 end if;
 select coalesce(sum(qty),0) into canonical from bb_inventory_v2.lot where product_code=p_code and pool_key='GOOD' and scope_key=p_scope;
 if technical is distinct from canonical then raise exception 'Canonical and legacy stock quantities disagree for correction';end if;
 select location_name into strict loc_name from public.locations where location_code=loc;
 t:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'transaction_id','TRX',6);
 k:=jsonb_build_array('row',t)::text;
 sign:=case when p_original is null then 1 else -1 end;
 m:=case when sign=1 then p_movement else public.bb_next_prefixed_id('public.stock_activity'::regclass,'movement_id','STK',6) end;
 insert into bb_inventory_v2.bridge_group values(k,m,
  case when sign=-1 then 'INVOICE_EDIT_RETURN' when p_invoice.batch_id is null then 'DIRECT_SALE' else 'BATCH_SALE' end,
  p_code,p_day,loc,auth.uid(),p_qty);
 e:=bb_inventory_v2.link_post(k,1,case when sign=1 then 'SALE' else 'SALE_REVERSAL' end,p_code,p_day,auth.uid(),p_qty,
  case when sign=1 then p_scope end,case when sign=-1 then p_scope end,
  case when sign=1 then p_expiry end,case when sign=-1 then p_expiry end,null,p_original);
 insert into bb_inventory_v2.bridge_row values(t,k,case when sign=1 then p_bucket else 'EXTERNAL' end,case when sign=-1 then p_bucket else 'EXTERNAL' end,p_qty);
 insert into public.stock_activity(transaction_id,batch_id,activity_date,activity_type,product_code,product_name_snapshot,qty,unit_snapshot,
  location_code,from_location_code,to_location_code,salesman_staff_id,salesman_name_snapshot,reference_no,related_invoice_no,note,source_created_at,movement_id,
  flow,movement_type,from_bucket,to_bucket,source_entity_type,source_id,source_name,customer_id,customer_name_snapshot,unit_cost,line_value,location_name_snapshot,expiry_date,client_request_id)
 values(t,p_invoice.batch_id,p_day,case when sign=1 then 'Stock Out' else 'Stock In' end,p_code,prod.product_name,p_qty,prod.unit,
  loc,case when sign=1 then loc end,case when sign=-1 then loc end,
  coalesce(b.salesman_staff_id,p_invoice.salesperson_staff_id),coalesce(b.salesman_name_snapshot,p_invoice.salesperson_name_snapshot),
  p_no,p_no,'Invoice quantity correction · '||p_invoice.invoice_id,now(),m,
  case when sign=1 then 'OUTFLOW' else 'INFLOW' end,
  case when sign=-1 then 'INVOICE_EDIT_RETURN' when p_invoice.batch_id is null then 'DIRECT_SALE' else 'BATCH_SALE' end,
  case when sign=1 then p_bucket else 'EXTERNAL' end,case when sign=-1 then p_bucket else 'EXTERNAL' end,
  'CUSTOMER',p_customer,p_customer_name,p_customer,p_customer_name,
  round(e.value_usd/p_qty,4),round(e.value_usd,2),loc_name,p_expiry,
  case when sign=-1 then 'INVOICE-EDIT-RETURN' when p_invoice.batch_id is null then 'INVOICE' else 'BATCH-INVOICE' end||':'||p_line||':'||t);
 insert into bb_inventory_v2.invoice_edit_post values(t,p_invoice.invoice_id,p_line,p_original,auth.uid(),p_day,e.event_id);
 if p_invoice.batch_id is not null then
  update public.stock_batch_items set
   pending_qty_snapshot=pending_qty_snapshot-sign*p_qty,sold_qty_snapshot=sold_qty_snapshot+sign*p_qty,
   purchased_pending_qty_snapshot=purchased_pending_qty_snapshot-case when p_bucket='BATCH_PENDING' then sign*p_qty else 0 end,
   purchased_sold_qty_snapshot=purchased_sold_qty_snapshot+case when p_bucket='BATCH_PENDING' then sign*p_qty else 0 end,
   zero_cost_pending_qty_snapshot=zero_cost_pending_qty_snapshot-case when p_bucket='BATCH_ZERO_COST' then sign*p_qty else 0 end,
   zero_cost_sold_qty_snapshot=zero_cost_sold_qty_snapshot+case when p_bucket='BATCH_ZERO_COST' then sign*p_qty else 0 end,
   updated_at=now(),source_updated_at=now()
  where batch_id=p_invoice.batch_id and product_code=p_code
   and pending_qty_snapshot-sign*p_qty>=0 and sold_qty_snapshot+sign*p_qty>=0
   and purchased_pending_qty_snapshot-case when p_bucket='BATCH_PENDING' then sign*p_qty else 0 end>=0
   and purchased_sold_qty_snapshot+case when p_bucket='BATCH_PENDING' then sign*p_qty else 0 end>=0
   and zero_cost_pending_qty_snapshot-case when p_bucket='BATCH_ZERO_COST' then sign*p_qty else 0 end>=0
   and zero_cost_sold_qty_snapshot+case when p_bucket='BATCH_ZERO_COST' then sign*p_qty else 0 end>=0;
  if not found then raise exception 'Batch technical counters disagree with correction';end if;
 end if;
end $$;

-- Pick technical legacy buckets server-side; the canonical cost is always
-- the moving-average pool. Expiry is selected independently by FEFO.
create function bb_inventory_v2.issue_invoice_delta(p_invoice public.invoices,p_move text,p_line text,p_code text,p_scope text,p_qty numeric,p_day date,p_no text,p_customer text,p_name text)
returns void language plpgsql security invoker set search_path='' as $$
declare zp numeric; pp numeric; zqty numeric; b text; q numeric; part record;
begin
 if p_invoice.batch_id is null then
  pp:=public.bb_stock_warehouse_purchased_qty_internal(p_code);
  zp:=public.bb_stock_warehouse_zero_cost_qty_internal(p_code);
 else
  select purchased_pending_qty_snapshot,zero_cost_pending_qty_snapshot into strict pp,zp from public.stock_batch_items where batch_id=p_invoice.batch_id and product_code=p_code for update;
 end if;
 if coalesce(pp,0)<0 or coalesce(zp,0)<0 or coalesce(pp,0)+coalesce(zp,0)<p_qty then raise exception 'Insufficient legacy source quantity for correction';end if;
 zqty:=least(p_qty,coalesce(zp,0));
 for b,q in select * from (values(case when p_invoice.batch_id is null then 'WAREHOUSE_ZERO_COST' else 'BATCH_ZERO_COST' end,zqty),
 (case when p_invoice.batch_id is null then 'WAREHOUSE_GOOD' else 'BATCH_PENDING' end,p_qty-zqty)) x(bucket,quantity)
 loop
  if q<=0 then continue;end if;
  for part in select * from bb_inventory_v2.plan_issue(p_code,p_scope,q,p_day,false) loop
   perform bb_inventory_v2.apply_invoice_stock_part(p_invoice,p_move,p_line,p_code,p_scope,b,part.qty,part.expiry_date,null,p_day,p_no,p_customer,p_name);
  end loop;
 end loop;
end $$;

create function bb_inventory_v2.correct_invoice_stock(p_invoice public.invoices,p_items jsonb,p_no text,p_customer text,p_name text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare cfg bb_inventory_v2.control%rowtype; day date:=(now() at time zone 'Asia/Phnom_Penh')::date; mv text; scope text;
 oldline public.invoice_lines%rowtype; n jsonb; code text; oldqty numeric; newqty numeric; delta numeric;
 r record; part record; target numeric; remaining numeric; alloc jsonb; result jsonb:='{}'; track boolean;
 batch public.stock_batches%rowtype;
begin
 select * into strict cfg from bb_inventory_v2.control where singleton for share;
 if not cfg.enabled or auth.uid() is null or not public.bb_is_active_user() or p_invoice.invoice_date<cfg.cutover
  or p_invoice.invoice_date<=cfg.locked_through or day<=cfg.locked_through or day<cfg.cutover or day<p_invoice.invoice_date then
  raise exception 'Invoice correction requires an open accounting period';end if;
 if exists(select 1 from jsonb_array_elements(p_items) x where (x->>'qty')::numeric<>(round((x->>'qty')::numeric,4))
  or (x->>'qty')::numeric>=1e14) then raise exception 'Invoice correction quantity exceeds legacy posting precision';end if;
 if exists(select 1 from public.sales_returns where invoice_id=p_invoice.invoice_id) then raise exception 'Quantity correction after physical return requires controlled review';end if;
 perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
 select stock_movement_id into mv from public.sales_stock_sync where invoice_id=p_invoice.invoice_id for update;
 if mv is null then
  mv:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'movement_id','STK',6);
  insert into public.sales_stock_sync(invoice_id,stock_movement_id,invoice_no_snapshot,invoice_date,sync_type,status)
   values(p_invoice.invoice_id,mv,p_no,p_invoice.invoice_date,case when p_invoice.batch_id is null then 'DIRECT' else 'BATCH' end,'Synced')
   on conflict(invoice_id) do update set stock_movement_id=excluded.stock_movement_id;
 end if;
 if p_invoice.batch_id is not null then
  select * into strict batch from public.stock_batches where batch_id=p_invoice.batch_id for update;
  if upper(coalesce(batch.status,'')) in ('CANCELLED','CANCELED') then raise exception 'Cancelled batch cannot be corrected';end if;
  if upper(coalesce(batch.status,''))='CLOSED' then
   update public.stock_batches set status='Open',cleared_at=null,closed_at=null,closed_by_staff_id=null,closed_by_name_snapshot=null
   where batch_id=batch.batch_id;
  end if;
 end if;
 scope:=case when p_invoice.batch_id is null then 'W:'||public.bb_stock_default_warehouse_internal() else 'B:'||p_invoice.batch_id end;
 -- Lock every affected SKU before computing any new carrying value.
 for code in select distinct x.c from (
  select product_code c from public.stock_activity where movement_id=mv
  union select value->>'productCode' from jsonb_array_elements(p_items)
  union select m.product_code from public.product_group_mapping m join jsonb_array_elements(p_items) j(value) on m.group_code=j.value->>'productGroupCode'
 ) x where x.c is not null order by x.c loop
  perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||code,0));
 end loop;
 -- Reverse reductions first, so replacement/increased lines can consume the
 -- restored quantity at the newly calculated average in the same transaction.
 for oldline in select * from public.invoice_lines where invoice_id=p_invoice.invoice_id order by line_no for update loop
  select value into n from jsonb_array_elements(p_items) where value->>'lineId'=oldline.line_id;
  newqty:=coalesce((n->>'qty')::numeric,0);oldqty:=oldline.qty;
  if newqty>=oldqty then continue;end if;
  if oldline.entry_type='GROUP' then
   select coalesce(sum(a.qty),0) into target from bb_inventory_v2.active_sale_rows(mv) a where split_part(a.client_request_id,':',2)=oldline.line_id;
   if target<>oldqty then raise exception 'Group issued stock does not match invoice quantity';end if;
   remaining:=oldqty-newqty;
   for r in select a.product_code,sum(a.qty) q,max(a.source_created_at) last_issue from bb_inventory_v2.active_sale_rows(mv) a
    where split_part(a.client_request_id,':',2)=oldline.line_id group by a.product_code order by last_issue desc nulls last,a.product_code
   loop
    exit when remaining=0;target:=least(remaining,r.q);
    for part in select * from bb_inventory_v2.invoice_delta_plan(p_invoice.invoice_id,oldline.line_id,r.product_code,scope,r.q,r.q-target,day) loop
     perform bb_inventory_v2.apply_invoice_stock_part(p_invoice,mv,oldline.line_id,r.product_code,scope,part.original_bucket,part.qty,part.expiry_date,part.original_sale_id,day,p_no,p_customer,p_name);
    end loop;
    remaining:=remaining-target;
   end loop;
   if remaining<>0 then raise exception 'Group original issue quantity insufficient';end if;
   continue;
  end if;
  select coalesce(p.track_stock,true) into strict track from public.products p where p.product_code=oldline.product_code;
  if not track then
   if exists(select 1 from public.stock_activity where movement_id=mv and split_part(client_request_id,':',2)=oldline.line_id) then raise exception 'Product stock tracking changed since invoice';end if;
   continue;
  end if;
  for part in select * from bb_inventory_v2.invoice_delta_plan(p_invoice.invoice_id,oldline.line_id,oldline.product_code,scope,oldqty,newqty,day) loop
   perform bb_inventory_v2.apply_invoice_stock_part(p_invoice,mv,oldline.line_id,oldline.product_code,scope,part.original_bucket,part.qty,part.expiry_date,part.original_sale_id,day,p_no,p_customer,p_name);
  end loop;
 end loop;
 for n in select value from jsonb_array_elements(p_items) order by (value->>'lineNo')::integer loop
  newqty:=(n->>'qty')::numeric;oldqty:=(n->>'oldQty')::numeric;delta:=newqty-oldqty;code:=n->>'productCode';
  if delta>0 then
   if n->>'entryType'='GROUP' then
    if p_invoice.batch_id is null then raise exception 'Group correction requires batch scope';end if;
    select coalesce(sum(a.qty),0) into target from bb_inventory_v2.active_sale_rows(mv) a where split_part(a.client_request_id,':',2)=n->>'lineId';
    if target<>oldqty then raise exception 'Group issued stock does not match invoice quantity';end if;
    remaining:=delta;
    for r in select i.product_code,least(i.pending_qty_snapshot,coalesce((
      select sum(l.qty) from bb_inventory_v2.lot l where l.product_code=i.product_code and l.pool_key='GOOD' and l.scope_key=scope
        and (l.expiry_key>=day)
     ),0)) q from public.stock_batch_items i join public.product_group_mapping m on m.product_code=i.product_code
     where i.batch_id=p_invoice.batch_id and m.group_code=n->>'productGroupCode' and m.use_group and lower(m.status)='active'
     order by i.product_code
    loop
     exit when remaining=0;target:=least(remaining,r.q);if target<=0 then continue;end if;
     perform bb_inventory_v2.issue_invoice_delta(p_invoice,mv,n->>'lineId',r.product_code,scope,target,day,p_no,p_customer,p_name);
     remaining:=remaining-target;
    end loop;
    if remaining<>0 then raise exception 'Insufficient eligible group stock for invoice correction';end if;
   else
    select coalesce(track_stock,true) into strict track from public.products where product_code=code;
    if not track and exists(select 1 from public.stock_activity a where a.movement_id=mv and split_part(a.client_request_id,':',2)=n->>'lineId') then raise exception 'Product stock tracking changed since invoice';end if;
    if track then
     perform bb_inventory_v2.invoice_delta_plan(p_invoice.invoice_id,n->>'lineId',code,scope,oldqty,newqty,day);
     perform bb_inventory_v2.issue_invoice_delta(p_invoice,mv,n->>'lineId',code,scope,delta,day,p_no,p_customer,p_name);
    end if;
   end if;
  end if;
  -- Restore the exact active source allocation for future return tools.
  if delta<>0 then
   select coalesce(jsonb_agg(jsonb_build_object('productCode',x.product_code,'source',x.source,'qty',x.q) order by x.product_code,x.source),'[]') into alloc
   from (select a.product_code,case when a.from_bucket in ('BATCH_ZERO_COST','WAREHOUSE_ZERO_COST') then 'ZERO_COST' else 'PURCHASED' end source,sum(a.qty) q
   from bb_inventory_v2.active_sale_rows(mv) a where split_part(a.client_request_id,':',2)=n->>'lineId' group by 1,2) x;
   result:=result||jsonb_build_object(n->>'lineId',alloc);
  end if;
 end loop;
 if p_invoice.batch_id is not null then
  update public.stock_batches b set sold_qty=(select coalesce(sum(sold_qty_snapshot),0) from public.stock_batch_items where batch_id=b.batch_id),
   updated_at=now(),source_updated_at=now() where batch_id=p_invoice.batch_id;
  if upper(coalesce(batch.status,''))='CLOSED' and not exists(select 1 from public.stock_batch_items where batch_id=batch.batch_id and pending_qty_snapshot>0) then
   update public.stock_batches set status=batch.status,cleared_at=batch.cleared_at,closed_at=batch.closed_at,
    closed_by_staff_id=batch.closed_by_staff_id,closed_by_name_snapshot=batch.closed_by_name_snapshot where batch_id=batch.batch_id;
  else
   perform public.bb_stock_refresh_batch_status_internal(p_invoice.batch_id);
  end if;
 end if;
 perform public.bb_stock_touch_revision_internal();
 return result;
end $$;

-- Only new correction lines suppress existing AFTER INSERT stock writers;
-- existing lines are updated in place, removed lines retain stock history.
create function bb_inventory_v2.write_invoice_edit_lines(p_invoice text,p_no text,p_items jsonb,p_alloc jsonb)
returns void language plpgsql security invoker set search_path='' as $$
declare n jsonb; lid text;
begin
 delete from public.invoice_lines l where l.invoice_id=p_invoice and not exists(select 1 from jsonb_array_elements(p_items) x where x->>'lineId'=l.line_id);
 for n in select value from jsonb_array_elements(p_items) order by (value->>'lineNo')::integer loop
  lid:=n->>'lineId';
  update public.invoice_lines set invoice_no_snapshot=p_no,product_name_snapshot=n->>'productName',
   product_barcode_snapshot=n->>'productBarcode',product_note=n->>'productNote',unit_snapshot=n->>'unit',
   qty=(n->>'qty')::numeric,unit_price=(n->>'unitPrice')::numeric,line_total=(n->>'qty')::numeric*(n->>'unitPrice')::numeric,
   stock_allocation_json=case when p_alloc?lid then p_alloc->lid else stock_allocation_json end
  where invoice_id=p_invoice and line_id=lid;
  if not found then
   insert into bb_inventory_v2.invoice_edit_insert_context values(txid_current(),p_invoice,lid);
   insert into public.invoice_lines(line_id,invoice_id,invoice_no_snapshot,line_no,entry_type,product_code,product_group_code,display_product_code,product_name_snapshot,product_barcode_snapshot,product_note,qty,unit_snapshot,unit_price,line_total,stock_allocation_json)
   values(lid,p_invoice,p_no,(n->>'lineNo')::integer,n->>'entryType',n->>'productCode',n->>'productGroupCode',n->>'displayProductCode',n->>'productName',n->>'productBarcode',n->>'productNote',(n->>'qty')::numeric,n->>'unit',(n->>'unitPrice')::numeric,(n->>'qty')::numeric*(n->>'unitPrice')::numeric,p_alloc->lid);
   delete from bb_inventory_v2.invoice_edit_insert_context where tx=txid_current() and invoice_id=p_invoice and line_id=lid;
  end if;
 end loop;
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
