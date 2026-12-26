-- CANDIDATE ONLY. Install after core.sql in an isolated copy of the legacy schema.
-- The legacy RPCs still authorize and write stock_activity. Deferred processing
-- sees the finished document, including bb_flow_expiry created later by
-- bb_flow_save. A failed bridge posting aborts the WHOLE legacy transaction.
-- Legacy monetary snapshots are not rewritten; V2 reporting uses its own journal.
begin;
create table bb_inventory_v2.bridge_group (
 bridge_key text primary key,
 movement_id text not null,
 kind text not null,
 product_code text not null,
 business_date date not null,
 report_location text not null,
 actor_id uuid not null,
 qty numeric(24,6) not null check(qty>0)
);
create table bb_inventory_v2.bridge_row (
 transaction_id text primary key,
 bridge_key text not null references bb_inventory_v2.bridge_group,
 source_bucket text,
 target_bucket text,
 qty numeric(24,6) not null check(qty>0)
);
create table bb_inventory_v2.bridge_event (
 event_id text primary key references bb_inventory_v2.event,
 bridge_key text not null references bb_inventory_v2.bridge_group
);
create index on bb_inventory_v2.bridge_row(bridge_key);
create index on bb_inventory_v2.bridge_event(bridge_key);
alter table bb_inventory_v2.bridge_group enable row level security;
alter table bb_inventory_v2.bridge_row enable row level security;
alter table bb_inventory_v2.bridge_event enable row level security;
revoke all on bb_inventory_v2.bridge_group,bb_inventory_v2.bridge_row,bb_inventory_v2.bridge_event from public,anon,authenticated;
create trigger bridge_group_immutable before update or delete on bb_inventory_v2.bridge_group for each row execute function bb_inventory_v2.protect_event();
create trigger bridge_row_immutable before update or delete on bb_inventory_v2.bridge_row for each row execute function bb_inventory_v2.protect_event();
create trigger bridge_event_immutable before update or delete on bb_inventory_v2.bridge_event for each row execute function bb_inventory_v2.protect_event();

-- Scope uses the actual debit/credit location, NOT the report location.
-- In particular, a batch transfer's source_id is the sending batch.
create function bb_inventory_v2.good_scope(a public.stock_activity,p_source boolean)
returns text language plpgsql immutable security invoker set search_path='' as $$
declare b text; k text;
begin
 b:=case when p_source then a.from_bucket else a.to_bucket end;
 if b in ('WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST') then
   k:=case when p_source then a.from_location_code else a.to_location_code end;
   if nullif(btrim(k),'') is null then raise exception 'Missing warehouse scope for %',a.transaction_id; end if;
   return 'W:'||k;
 elsif b in ('BATCH_PENDING','BATCH_ZERO_COST') then
   if p_source and a.movement_type='BATCH_TRANSFER' then
     if a.source_entity_type is distinct from 'BATCH_TRANSFER' then raise exception 'Unverified batch transfer source';end if;
     k:=a.source_id;
   else k:=a.batch_id; end if;
   if nullif(btrim(k),'') is null then raise exception 'Missing batch scope for %',a.transaction_id; end if;
   return 'B:'||k;
 end if;
 return null;
end $$;

create function bb_inventory_v2.link_post(
 p_key text,p_part integer,p_kind text,p_code text,p_day date,p_actor uuid,
 p_qty numeric,p_from text,p_to text,p_from_expiry date,p_to_expiry date,
 p_value numeric default null,p_original text default null,p_damage text default null
) returns bb_inventory_v2.event language plpgsql security invoker set search_path='' as $$
declare e bb_inventory_v2.event%rowtype;
begin
 e:=bb_inventory_v2.post('bridge:'||p_key||':'||p_part,p_kind,p_code,p_day,p_actor::text,p_key,
 p_qty,p_from,p_to,p_from_expiry,p_to_expiry,p_value,p_damage,p_original);
 insert into bb_inventory_v2.bridge_event values(e.event_id,p_key);
 return e;
end $$;

-- One row-at-a-time for receipts, sale, and reversals, where individual cost
-- provenance matters. One group per movement/product for split-source flow
-- documents, where expiry quantities are written separately by bb_flow_save.
create function bb_inventory_v2.process_flow(a public.stock_activity,p_actor uuid)
returns void language plpgsql security invoker set search_path='' as $$
declare
 k text:=jsonb_build_array('flow',a.movement_id,a.product_code)::text;
 sr text; ds text; q numeric; n integer:=0; f record; r record;
 manual_qty numeric; adj_qty numeric; pending_manual numeric:=0;
 posted numeric:=0; manual_target record; remaining numeric;
begin
 if exists(select 1 from bb_inventory_v2.bridge_group where bridge_key=k) then return;end if;
 sr:=bb_inventory_v2.good_scope(a,true); ds:=bb_inventory_v2.good_scope(a,false);
 if a.movement_type='RECEIVE_FROM_CLIENT' then
   if a.from_bucket is distinct from 'EXTERNAL' or ds is null or sr is not null then raise exception 'Invalid free receipt scope';end if;
 else
   if sr is null or ds is null or sr=ds then raise exception 'Invalid internal transfer scope';end if;
 end if;
 -- Same legacy document may be split into paid/free rows. This grouping uses
 -- both bucket categories, never interprets a paid/free split as value.
 if exists(select 1 from public.stock_activity s where s.movement_id=a.movement_id and s.product_code=a.product_code and
 (s.movement_type is distinct from a.movement_type or s.activity_date is distinct from a.activity_date
  or bb_inventory_v2.good_scope(s,true) is distinct from sr or bb_inventory_v2.good_scope(s,false) is distinct from ds
  or s.qty<=0 or s.qty<>round(s.qty,6))) then raise exception 'Inconsistent stock flow %',a.movement_id;end if;
 select sum(s.qty) into q from public.stock_activity s where s.movement_id=a.movement_id and s.product_code=a.product_code;
 insert into bb_inventory_v2.bridge_group values(k,a.movement_id,a.movement_type,a.product_code,a.activity_date,a.location_code,p_actor,q);
 insert into bb_inventory_v2.bridge_row
 select s.transaction_id,k,s.from_bucket,s.to_bucket,s.qty from public.stock_activity s where s.movement_id=a.movement_id and s.product_code=a.product_code;
 if exists(select 1 from public.bb_flow_expiry x where x.movement_id=a.movement_id and x.product_code=a.product_code) then
   -- Validate the entire expiry plan against the legacy movement. Manual
   -- Back Sale has paired unknown-out and newly verified date-in rows.
   if exists(select 1 from public.bb_flow_expiry x where x.movement_id=a.movement_id and x.product_code=a.product_code and
     (x.actor is distinct from p_actor or x.qty is null or x.qty<=0 or x.qty<>round(x.qty,6) or (x.expiry_date is not null and not isfinite(x.expiry_date))
      or not coalesce(((x.src is not distinct from sr and x.dst is not distinct from ds)
       or (a.movement_type='BACK_SALE' and ((x.src=sr and x.dst is null and x.expiry_date is null)
          or (x.src is null and x.dst=ds and x.expiry_date is not null)))),false))) then
     raise exception 'Expiry plan scope/actor mismatch for %',a.movement_id;
   end if;
   select coalesce(sum(x.qty) filter(where x.src is not distinct from sr and x.dst is not distinct from ds),0),
    coalesce(sum(x.qty) filter(where sr is not null and x.src=sr and x.dst is null),0),
    coalesce(sum(x.qty) filter(where sr is not null and x.src is null and x.dst=ds),0)
   into posted,manual_qty,adj_qty
   from public.bb_flow_expiry x where x.movement_id=a.movement_id and x.product_code=a.product_code;
   if manual_qty<>adj_qty or posted+manual_qty<>q then raise exception 'Expiry plan quantity mismatch for %',a.movement_id;end if;
   for f in select * from public.bb_flow_expiry x where x.movement_id=a.movement_id and x.product_code=a.product_code
    and x.src is not distinct from sr and x.dst is not distinct from ds order by x.request_id,x.line_no
   loop
    n:=n+1;
    if sr is null then
      if f.expiry_date is null then raise exception 'New free receipt needs actual expiry';end if;
      perform bb_inventory_v2.link_post(k,n,'FREE_RECEIPT',a.product_code,a.activity_date,p_actor,f.qty,null,ds,null,f.expiry_date,0);
    else
      perform bb_inventory_v2.link_post(k,n,'TRANSFER',a.product_code,a.activity_date,p_actor,f.qty,sr,ds,f.expiry_date,f.expiry_date);
    end if;
   end loop;
   if manual_qty>0 then
    -- Validate manual pairs, not merely matching total. The destination expiry
    -- correction never introduces or destroys value or stock quantity.
    for f in select * from public.bb_flow_expiry x where x.movement_id=a.movement_id and x.product_code=a.product_code
      and x.src=sr and x.dst is null order by x.request_id,x.line_no
    loop
     select x.* into manual_target from public.bb_flow_expiry x where x.request_id=f.request_id and x.line_no=f.line_no+1
       and x.movement_id=a.movement_id and x.product_code=a.product_code and x.src is null and x.dst=ds and x.expiry_date is not null and x.qty=f.qty;
     if not found then raise exception 'Unpaired manual Back Sale expiry';end if;
     n:=n+1;perform bb_inventory_v2.link_post(k,n,'TRANSFER',a.product_code,a.activity_date,p_actor,f.qty,sr,ds,null,null);
     n:=n+1;perform bb_inventory_v2.link_post(k,n,'EXPIRY_ADJUST',a.product_code,a.activity_date,p_actor,f.qty,ds,ds,null,manual_target.expiry_date);
     pending_manual:=pending_manual+f.qty;
    end loop;
    if pending_manual<>manual_qty then raise exception 'Incomplete manual expiry matching';end if;
   end if;
 else
   -- Older direct RPCs do not always provide per-date parts. Never manufacture
   -- a date. A dated movement row is explicit; otherwise only an entirely
   -- unknown source balance may be carried forward without a date plan.
   for r in select s.* from public.stock_activity s where s.movement_id=a.movement_id and s.product_code=a.product_code order by s.transaction_id loop
    n:=n+1;
    if sr is null then
     if r.expiry_date is null then raise exception 'New free receipt needs actual expiry';end if;
     perform bb_inventory_v2.link_post(k,n,'FREE_RECEIPT',a.product_code,a.activity_date,p_actor,r.qty,null,ds,null,r.expiry_date,0);
    else
     if r.expiry_date is null and exists(select 1 from bb_inventory_v2.lot l where l.product_code=a.product_code and l.pool_key='GOOD' and l.scope_key=sr and l.qty>0 and isfinite(l.expiry_key))
     then raise exception 'Explicit expiry allocation required for dated stock';end if;
     perform bb_inventory_v2.link_post(k,n,'TRANSFER',a.product_code,a.activity_date,p_actor,r.qty,sr,ds,r.expiry_date,r.expiry_date);
    end if;
   end loop;
 end if;
end $$;

-- Resolve reversal provenance by immutable return ID, invoice ID, invoice line
-- ID and source bucket. Never match the printed invoice number alone.
create function bb_inventory_v2.process_reversal(a public.stock_activity,p_actor uuid,p_key text)
returns void language plpgsql security invoker set search_path='' as $$
declare
 ret public.sales_returns%rowtype; orig record; part record;
 cancel boolean:=a.movement_type='INVOICE_CANCELLATION';
 invoice_key text; original_tx text; wanted numeric:=a.qty; use_qty numeric;
 dest text:=bb_inventory_v2.good_scope(a,false); n integer:=0; d date;
begin
 if a.from_bucket is distinct from 'EXTERNAL' or dest is null then raise exception 'Invalid reversal destination';end if;
 if cancel then
   if split_part(a.client_request_id,':',1) is distinct from 'INVOICE-CANCEL' then raise exception 'Missing cancellation provenance';end if;
   invoice_key:=split_part(a.client_request_id,':',2);
   original_tx:=split_part(a.client_request_id,':',3);
   if nullif(invoice_key,'') is null or nullif(original_tx,'') is null or a.reference_no is distinct from invoice_key then raise exception 'Invalid cancellation provenance';end if;
 else
   select * into ret from public.sales_returns s where s.return_id=a.reference_no;
   if not found or nullif(ret.line_id,'') is null then raise exception 'Missing original invoice return line';end if;
   invoice_key:=ret.invoice_id;
   if a.activity_date is distinct from ret.return_date then raise exception 'Return business date mismatch';end if;
 end if;
 for orig in
   select s.* from public.stock_activity s join public.sales_stock_sync sy on sy.stock_movement_id=s.movement_id
   where sy.invoice_id=invoice_key and s.product_code=a.product_code and s.from_bucket in ('BATCH_PENDING','BATCH_ZERO_COST','WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST')
     and s.to_bucket='EXTERNAL' and s.movement_type in ('DIRECT_SALE','BATCH_SALE','CANCELLED_SALE')
     and ((cancel and s.transaction_id=original_tx and s.from_bucket=a.to_bucket) or
       (not cancel and split_part(s.client_request_id,':',2)=ret.line_id and s.movement_type<>'CANCELLED_SALE'
        and (s.from_bucket in ('BATCH_ZERO_COST','WAREHOUSE_ZERO_COST'))=(a.to_bucket in ('BATCH_ZERO_COST','WAREHOUSE_ZERO_COST'))))
   order by s.source_created_at nulls last,s.transaction_id
 loop
   -- New cost basis is the immutable V2 sale part, not a recalculated legacy
   -- average. Before-cutover sales require separately approved seed rows
   -- keyed 'legacy:<original stock transaction_id>'.
   for part in
    select e.event_id original_id,e.qty base_qty,e.source_expiry,
      coalesce((select sum(z.qty) from bb_inventory_v2.event z where z.original_sale_id=e.event_id),0) used_qty
    from bb_inventory_v2.bridge_row br join bb_inventory_v2.bridge_event bl using(bridge_key)
    join bb_inventory_v2.event e using(event_id)
    where br.transaction_id=orig.transaction_id and e.kind='SALE'
    union all
    select l.original_sale_id,l.remaining_qty,orig.expiry_date,
      coalesce((select sum(z.qty) from bb_inventory_v2.event z where z.original_sale_id=l.original_sale_id),0)
    from bb_inventory_v2.legacy_sale_basis l
    where l.original_sale_id='legacy:'||orig.transaction_id and l.product_code=a.product_code
      and orig.activity_date<(select cutover from bb_inventory_v2.control where singleton)
      and not exists(select 1 from bb_inventory_v2.bridge_row br where br.transaction_id=orig.transaction_id)
    order by 1
   loop
    exit when wanted=0;
    use_qty:=least(wanted,greatest(part.base_qty-part.used_qty,0));
    if use_qty<=0 then continue;end if;
    -- Cancellation restores the exact issued lot. A physical customer return
    -- may be a different lot: only record a date actually supplied, otherwise
    -- keep it explicitly Unknown.
    d:=case when cancel then part.source_expiry else a.expiry_date end;
    n:=n+1;
    perform bb_inventory_v2.link_post(p_key,n,'SALE_REVERSAL',a.product_code,a.activity_date,p_actor,use_qty,null,dest,null,d,null,part.original_id);
    wanted:=wanted-use_qty;
   end loop;
   exit when wanted=0;
 end loop;
 if wanted<>0 then raise exception 'Original available COGS missing for return % (% units)',a.transaction_id,wanted;end if;
end $$;

create function bb_inventory_v2.process_legacy(a public.stock_activity,p_actor uuid)
returns void language plpgsql security invoker set search_path='' as $$
declare k text:=jsonb_build_array('row',a.transaction_id)::text; p record; n integer:=0; sr text; ds text; line_key text;
begin
 if exists(select 1 from bb_inventory_v2.bridge_row where transaction_id=a.transaction_id) then
   if a.movement_type='STAFF_ALLOWANCE' and not exists(select 1 from bb_inventory_v2.allowance_expense where movement_id=a.movement_id)
   then raise exception 'Allowance monetary link was not finalized';end if;
   return;
 end if;
 if nullif(a.movement_id,'') is null or nullif(a.location_code,'') is null or a.qty is null or a.qty<=0 or a.qty<>round(a.qty,6)
 or a.activity_date<(select cutover from bb_inventory_v2.control where singleton) then raise exception 'Invalid or locked legacy movement';end if;
 -- Acquire before FEFO planning and reversal balance calculation. In a
 -- concurrent multi-SKU deadlock PostgreSQL rolls back the entire request;
 -- the final integration must acquire document SKU locks in sorted order.
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||a.product_code,0));
 if a.movement_type in ('RECEIVE_FROM_CLIENT','BATCH_STOCK','BATCH_TRANSFER','BACK_SALE','BATCH_EDIT') then
   perform bb_inventory_v2.process_flow(a,p_actor); return;
 end if;
 if a.movement_type in ('STOCK_DAMAGE','BATCH_DAMAGE_REPORT') then
   perform bb_inventory_v2.process_damage(a,p_actor); return;
 end if;
 insert into bb_inventory_v2.bridge_group values(k,a.movement_id,a.movement_type,a.product_code,a.activity_date,a.location_code,p_actor,a.qty);
 insert into bb_inventory_v2.bridge_row values(a.transaction_id,k,a.from_bucket,a.to_bucket,a.qty);
 if a.movement_type='PURCHASE' then
   ds:=bb_inventory_v2.good_scope(a,false);
   if a.from_bucket is distinct from 'EXTERNAL' or ds is null or a.expiry_date is null or nullif(a.purchase_item_id,'') is null
    or a.line_value is null or a.line_value<0 then raise exception 'Purchase must have approved purchase line, value and expiry';end if;
   perform bb_inventory_v2.link_post(k,1,'PURCHASE_RECEIPT',a.product_code,a.activity_date,p_actor,a.qty,null,ds,null,a.expiry_date,round(a.line_value,6));
 elsif a.movement_type in ('DIRECT_SALE','BATCH_SALE') then
   sr:=bb_inventory_v2.good_scope(a,true);
   line_key:=split_part(a.client_request_id,':',2);
   if a.to_bucket is distinct from 'EXTERNAL' or sr is null or nullif(line_key,'') is null
    or split_part(a.client_request_id,':',1) is distinct from (case when a.movement_type='DIRECT_SALE' then 'INVOICE' else 'BATCH-INVOICE' end)
    or not exists(select 1 from public.invoice_lines i join public.sales_stock_sync sy using(invoice_id) where i.line_id=line_key and sy.stock_movement_id=a.movement_id)
   then raise exception 'Unverified original invoice line';end if;
   for p in select * from bb_inventory_v2.plan_issue(a.product_code,sr,a.qty,a.activity_date,false) loop
     n:=n+1;perform bb_inventory_v2.link_post(k,n,'SALE',a.product_code,a.activity_date,p_actor,p.qty,sr,null,p.expiry_date,null);
   end loop;
 elsif a.movement_type in ('DIRECT_SALE_RETURN','BATCH_SALE_RETURN','POSTCLOSE_SALE_RETURN','INVOICE_CANCELLATION') then
   perform bb_inventory_v2.process_reversal(a,p_actor,k);
 else
   -- Never silently accept an unintegrated financial path. These operations
   -- need explicit source/provenance and corresponding financial postings.
   raise exception 'Inventory V2 bridge does not support % yet',a.movement_type;
 end if;
end $$;

create function bb_inventory_v2.stock_activity_bridge()
returns trigger language plpgsql security definer set search_path='' as $$
declare a public.stock_activity%rowtype; caller uuid;
begin
 if not (select enabled from bb_inventory_v2.control where singleton) then return null;end if;
 caller:=auth.uid();
 if caller is null or public.bb_is_active_user() is not true then raise exception 'Active authenticated stock actor required';end if;
 -- Existing RLS has no stock_activity direct_write policy. This internal
 -- trigger runs only after the existing permission-checked writer. Do not
 -- grant app roles direct mutation rights, even when using a service bot.
 select * into a from public.stock_activity where transaction_id=new.transaction_id;
 if not found then raise exception 'Stock activity removed prior to posting';end if;
 -- If same-transaction cancellation reclassified a just-inserted sale,
 -- honor the original INSERT event; the inverse has a later trigger event.
 if a.movement_type='CANCELLED_SALE' and new.movement_type in ('DIRECT_SALE','BATCH_SALE') then a.movement_type:=new.movement_type;end if;
 perform bb_inventory_v2.process_legacy(a,caller);
 return null;
end $$;

-- The legacy UI may still update controller and expiry metadata after insert.
-- All economic fields otherwise remain immutable. Preserve history and use
-- explicit compensating events; invoice and purchase edits need new adapters.
create function bb_inventory_v2.guard_legacy_mutation()
returns trigger language plpgsql security definer set search_path='' as $$
declare ignored text[]:=array['updated_at','expiry_date','inventory_controller_staff_id','inventory_controller_name_snapshot'];
begin
 if not (select enabled from bb_inventory_v2.control where singleton) then
   if tg_op='DELETE' then return old;elsif tg_op='TRUNCATE' then return null;else return new;end if;
 end if;
 if tg_op<>'UPDATE' then raise exception 'Inventory V2 forbids destructive stock history changes';end if;
 if new.expiry_date is distinct from old.expiry_date and
   (old.activity_date<(select cutover from bb_inventory_v2.control where singleton)
    or exists(select 1 from bb_inventory_v2.bridge_row where transaction_id=old.transaction_id))
 then raise exception 'Use an audited expiry adjustment';end if;
 if old.movement_type in ('DIRECT_SALE','BATCH_SALE') and new.movement_type='CANCELLED_SALE' then
   if not exists(select 1 from public.stock_activity s where s.movement_type='INVOICE_CANCELLATION' and split_part(s.client_request_id,':',3)=old.transaction_id and s.qty=old.qty and s.product_code=old.product_code)
   then raise exception 'Missing cancellation inverse';end if;
   ignored:=array_append(ignored,'movement_type');
 end if;
 if (to_jsonb(old)-ignored) is distinct from (to_jsonb(new)-ignored) then raise exception 'Inventory V2 requires an immutable compensating posting';end if;
 return new;
end $$;

create constraint trigger bb_inventory_v2_post_legacy after insert on public.stock_activity
 deferrable initially deferred for each row execute function bb_inventory_v2.stock_activity_bridge();
create trigger bb_inventory_v2_protect_legacy before update or delete on public.stock_activity
 for each row execute function bb_inventory_v2.guard_legacy_mutation();
create trigger bb_inventory_v2_protect_truncate before truncate on public.stock_activity
 for each statement execute function bb_inventory_v2.guard_legacy_mutation();
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
