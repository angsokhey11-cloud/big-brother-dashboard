-- Private cutover preparation. Import approved historical balances, not
-- simulated history. The original legacy records remain untouched.
begin;
alter table bb_inventory_v2.obligation alter column source_event drop not null;
alter table bb_inventory_v2.obligation add column opening_ref text,
 add column opening_settled_qty numeric(24,6) not null default 0,
 add column opening_settled_basis numeric(24,6) not null default 0,
 add column opening_paid_usd numeric(24,2) not null default 0,
 add constraint obligation_origin check(
  ((source_event is not null and opening_ref is null and opening_settled_qty=0 and opening_settled_basis=0 and opening_paid_usd=0)
    or (source_event is null and nullif(btrim(opening_ref),'') is not null))
  and opening_settled_qty>=0 and opening_settled_qty<qty
  and opening_settled_basis>=0 and opening_settled_basis<=value_usd
  and opening_paid_usd>=0 and (kind='RECOVERY' or opening_paid_usd=0)
  and (kind<>'RECOVERY' or opening_settled_qty=0));
create table bb_inventory_v2.opening_approval (
 snapshot_ref text primary key, approved_document jsonb not null, prepared_at timestamptz not null default clock_timestamp()
);
create table bb_inventory_v2.opening_held_pool (
 report_id bigint not null references public.bb_batch_damage_reports(report_id),
 product_code text not null, pool_key text not null check(pool_key like 'D:%'),
 primary key(report_id,pool_key), unique(product_code,pool_key),
 foreign key(product_code,pool_key) references bb_inventory_v2.pool
);
alter table bb_inventory_v2.opening_approval enable row level security;
alter table bb_inventory_v2.opening_held_pool enable row level security;
revoke all on bb_inventory_v2.opening_approval,bb_inventory_v2.opening_held_pool from public,anon,authenticated;
create trigger opening_approval_immutable before update or delete on bb_inventory_v2.opening_approval for each row execute function bb_inventory_v2.protect_event();
create trigger opening_held_immutable before update or delete on bb_inventory_v2.opening_held_pool for each row execute function bb_inventory_v2.protect_event();

create or replace view bb_inventory_v2.open_obligations with(security_invoker=true) as
select o.obligation_id,o.kind,o.product_code,
 case when o.kind='RECOVERY' then case when o.value_usd-o.opening_settled_basis-coalesce(r.value,0)=0 then 0::numeric else o.qty end
 else o.qty-o.opening_settled_qty-coalesce(s.qty,0) end remaining_qty,
 case when o.kind='RECOVERY' then o.value_usd-o.opening_settled_basis-coalesce(r.value,0)
 else o.value_usd-o.opening_settled_basis-coalesce(s.value,0) end remaining_value_usd
from bb_inventory_v2.obligation o
left join(select obligation_id,sum(qty) qty,sum(basis_usd) value from bb_inventory_v2.obligation_settlement group by 1) s using(obligation_id)
left join(select obligation_id,sum(basis_usd) value from bb_inventory_v2.recovery_payment_part group by 1) r using(obligation_id);
-- Index actual settlement/source lookup paths (the rehearsal advisor flagged
-- the four unindexed V2 foreign keys before this candidate).
create index on bb_inventory_v2.damage_receipt_part(receipt_event);
create index on bb_inventory_v2.obligation_settlement(obligation_id);
create index on bb_inventory_v2.receipt_event_share(receipt_event_id);
create index on bb_inventory_v2.recovery_payment_part(obligation_id);
create index on bb_inventory_v2.obligation(source_ref,kind,product_code);
-- Both newly reported and carried-forward held damage use the same verified
-- pool-to-report mapping; no invented historical event or movement.
create view bb_inventory_v2.held_report_pool with(security_invoker=true) as
select distinct r.report_id,e.product_code,e.target_pool pool_key
from public.bb_batch_damage_reports r
join bb_inventory_v2.bridge_group g on g.movement_id=r.movement_id and g.product_code=r.product_code and g.kind='BATCH_DAMAGE_REPORT'
join bb_inventory_v2.bridge_event b using(bridge_key)
join bb_inventory_v2.event e on e.event_id=b.event_id and e.kind='DAMAGE'
union
select report_id,product_code,pool_key from bb_inventory_v2.opening_held_pool;
revoke all on bb_inventory_v2.open_obligations,bb_inventory_v2.held_report_pool from public,anon,authenticated;

-- Exact-source guarded amendments to preserve cumulative legacy settlements
-- without reporting any opening entry as new-period income, expense or COGS.
do $patch$
declare d text; old text; new text;
begin
 d:=pg_get_functiondef('bb_inventory_v2.settlement_basis(text,text,numeric,date)'::regprocedure);
 if md5(d)<>'3d91e947ab05b468d7b4d83e123f3db7' then raise exception 'Settlement basis source drift';end if;
 old:='if q+p_qty>b.qty then';new:='if q+p_qty>b.qty-b.opening_settled_qty then';
 d:=replace(d,old,new);
 d:=replace(d,'return round(b.value_usd*(q+p_qty)/b.qty,6)-v;', 'return round((b.value_usd-b.opening_settled_basis)*(q+p_qty)/(b.qty-b.opening_settled_qty),6)-v;');
 execute d;

 d:=pg_get_functiondef('bb_inventory_v2.save_exchange_receipt(jsonb,text,date,text,text,text,text,text,text)'::regprocedure);
 if md5(d)<>'c425289b1c96da05879f02d2139bba91' then raise exception 'Exchange source drift';end if;
 old:='  if claim_qty is distinct from x.exchange_qty';
 new:='  select prior_qty+coalesce(sum(o.opening_settled_qty),0),prior_value+coalesce(sum(o.opening_settled_basis),0) into prior_qty,prior_value from bb_inventory_v2.obligation o where o.source_ref=x.clearance_transaction_id and o.kind=''EXCHANGE'';
  if claim_qty is distinct from x.exchange_qty';
 if strpos(d,old)=0 then raise exception 'Exchange opening anchor missing';end if;
 execute replace(d,old,new);

 d:=pg_get_functiondef('bb_inventory_v2.link_recovery_payment(jsonb,text,jsonb)'::regprocedure);
 if md5(d)<>'e322191796e282c640421e62c89694ea' then raise exception 'Recovery source drift';end if;
 d:=replace(d,'req text:=nullif', 'opening_paid numeric;opening_basis numeric;req text:=nullif');
 old:=' if prior_paid+pay.payment_amount_usd>rec.recovery_value';
 new:=' select coalesce(sum(o.opening_paid_usd),0),coalesce(sum(o.opening_settled_basis),0) into opening_paid,opening_basis from bb_inventory_v2.obligation o where o.source_ref=rec.clearance_transaction_id and o.kind=''RECOVERY'' and o.product_code=rec.product_code;
 prior_paid:=prior_paid+opening_paid;prior_basis:=prior_basis+opening_basis;
 if prior_paid+pay.payment_amount_usd>rec.recovery_value';
 if strpos(d,old)=0 then raise exception 'Recovery opening anchor missing';end if;
 d:=replace(d,old,new);
 old:='want:=round(total*rec.recovered_amount_usd/rec.recovery_value,6)-prior_basis;';
 new:='want:=opening_basis+round((total-opening_basis)*(rec.recovered_amount_usd-opening_paid)/(rec.recovery_value-opening_paid),6)-prior_basis;';
 if strpos(d,old)=0 then raise exception 'Recovery basis anchor missing';end if;
 execute replace(d,old,new);

 d:=pg_get_functiondef('bb_inventory_v2.receive_reported_parts(text,text,text,text,jsonb,text,text,date,text,text)'::regprocedure);
 if md5(d)<>'57ef43ca77795b34e1df7c7f3d551071' then raise exception 'Held receipt source drift';end if;
 old:='join bb_inventory_v2.bridge_group g on g.movement_id=r.movement_id and g.product_code=r.product_code and g.kind=''BATCH_DAMAGE_REPORT''
   join bb_inventory_v2.bridge_event be using(bridge_key)
   join bb_inventory_v2.event e on e.event_id=be.event_id and e.kind=''DAMAGE''
   join bb_inventory_v2.lot z on z.product_code=e.product_code and z.pool_key=e.target_pool';
 new:='join bb_inventory_v2.held_report_pool h on h.report_id=r.report_id and h.product_code=r.product_code
   join bb_inventory_v2.lot z on z.product_code=h.product_code and z.pool_key=h.pool_key';
 if strpos(d,old)=0 then raise exception 'Held receipt anchor missing';end if;execute replace(d,old,new);
 d:=pg_get_functiondef('bb_inventory_v2.damage_pending_payload(text,jsonb,boolean)'::regprocedure);
 if md5(d)<>'afc26fa54c34d032537ea2022bb91ef6' then raise exception 'Held reader source drift';end if;
 if strpos(d,old)=0 then raise exception 'Held reader anchor missing';end if;execute replace(d,old,new);
end $patch$;

-- The one-shot preparation wrapper accepts only an explicitly approved
-- accounting document. It seeds the opening pools and remaining obligations
-- atomically, but does not flip the enable gate or create any stock event.
-- Freeze writes and refresh the reconciliation before calling. The caller
-- supplies real values and expiry dates or explicit null (Unknown).
create function bb_inventory_v2.seed_approved_opening(
 p_cutover date,p_snapshot text,p_pools jsonb,p_lots jsonb,p_legacy jsonb,
 p_obligations jsonb,p_damage jsonb,p_held jsonb,p_approval_ref text
) returns jsonb language plpgsql security invoker set search_path='' as $$
declare x record; src_row record; original_qty numeric; settled_qty numeric; booked numeric; paid numeric; day date; oid text; prior_value numeric;
begin
 if p_cutover is null or not isfinite(p_cutover) or extract(day from p_cutover)<>1
 or nullif(btrim(p_approval_ref),'') is null
 or jsonb_typeof(p_obligations) is distinct from 'array'
 or jsonb_typeof(p_damage) is distinct from 'array'
 or jsonb_typeof(p_held) is distinct from 'array'
 then raise exception 'Month-start cutoff and approved opening document required';end if;
 perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
 if exists(select 1 from public.stock_activity where activity_date>=p_cutover) then raise exception 'Legacy stock posting on or after cutoff; refresh opening snapshot';end if;
 perform bb_inventory_v2.seed_opening(p_cutover,p_snapshot,p_pools,p_lots,p_legacy);
 -- Reconcile the canonical physical quantities against the existing stock
 -- register; approval can choose documented value and actual expiry, not
 -- silently alter any operational stock count. Reconcile discrepancies first.
 if exists(
  with actual as (
   select product_code,warehouse_good+warehouse_zero_cost warehouse_qty,damaged damage_qty
   from public.bb_stock_product_rows_zero_cost_v1_internal()
  ), seeded as (
   select product_code,coalesce(sum(qty) filter(where scope_key like 'W:%'),0) warehouse_qty,
    coalesce(sum(qty) filter(where scope_key like 'D:%' and scope_key not like 'D:HELD:%'),0) damage_qty
   from bb_inventory_v2.lot group by 1
  )
  select 1 from actual a full join seeded s using(product_code)
  where coalesce(a.warehouse_qty,0)<>coalesce(s.warehouse_qty,0) or coalesce(a.damage_qty,0)<>coalesce(s.damage_qty,0)
 ) then raise exception 'Opening warehouse or damage quantity differs from existing stock register';end if;
 if exists(
  with actual as (
   select i.batch_id,i.product_code,i.pending_qty_snapshot qty from public.stock_batch_items i join public.stock_batches h using(batch_id) where upper(h.status)='OPEN'
  ), seeded as (
   select substr(scope_key,3) batch_id,product_code,sum(qty) qty from bb_inventory_v2.lot where scope_key like 'B:%' group by 1,2
  )
  select 1 from actual a full join seeded s using(batch_id,product_code) where coalesce(a.qty,0)<>coalesce(s.qty,0)
 ) then raise exception 'Opening batch quantity differs from existing open batch register';end if;
 if exists(select 1 from bb_inventory_v2.lot l where l.qty>0 and (l.scope_key like 'W:%' or (l.scope_key like 'D:%' and l.scope_key not like 'D:HELD:%')) and not exists(select 1 from public.locations loc where loc.location_code=substr(l.scope_key,3)))
 or exists(select 1 from bb_inventory_v2.pool p where p.qty>0 and not exists(select 1 from public.products m where m.product_code=p.product_code and coalesce(m.track_stock,true) and upper(coalesce(m.item_type,'PRODUCT'))='PRODUCT'))
 then raise exception 'Opening location or tracked SKU not found';end if;
 -- Every supplied historical reversal basis must identify an actual issued
 -- physical SKU and must not exceed the original stock row.
 if exists(select 1 from bb_inventory_v2.legacy_sale_basis b left join public.stock_activity a on b.original_sale_id='legacy:'||a.transaction_id
 where a.transaction_id is null or a.activity_date>=p_cutover or a.product_code is distinct from b.product_code or a.qty<b.remaining_qty
 or a.movement_type not in ('DIRECT_SALE','BATCH_SALE') or a.to_bucket is distinct from 'EXTERNAL' or a.from_bucket not in ('WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST','BATCH_PENDING','BATCH_ZERO_COST'))
 then raise exception 'Invalid original legacy sale basis';end if;
 -- Original quantities and historical consumption come from existing records.
 -- Exact carrying values and historical basis must be explicitly approved.
 for x in select * from jsonb_to_recordset(p_obligations) as j(kind text,source_ref text,product_code text,original_value_usd numeric,settled_basis_usd numeric,evidence_ref text) loop
  if x.kind is null or x.kind not in ('BORROW','EXCHANGE','RECOVERY','WRITEOFF') or nullif(btrim(x.evidence_ref),'') is null
  or x.original_value_usd is null or x.original_value_usd<0 or x.original_value_usd<>round(x.original_value_usd,6)
  or x.settled_basis_usd is null or x.settled_basis_usd<0 or x.settled_basis_usd>x.original_value_usd or x.settled_basis_usd<>round(x.settled_basis_usd,6)
  then raise exception 'Invalid approved obligation basis';end if;
  paid:=0;
  if x.kind='BORROW' then
   select i.borrowed_qty,i.cleared_qty,round(i.borrowed_qty*i.cost_basis_snapshot,2),h.borrow_date
   into strict original_qty,settled_qty,booked,day from public.stock_customer_borrow_items i join public.stock_customer_borrows h using(borrow_id)
   where i.borrow_id=x.source_ref and i.product_code=x.product_code and i.borrowed_qty>i.cleared_qty;
   if x.settled_basis_usd<>round(x.original_value_usd*settled_qty/original_qty,6) then raise exception 'Historical loan basis mismatch';end if;
  elsif x.kind='EXCHANGE' then
   select i.exchange_qty,i.received_qty,i.exchange_value,i.clearance_date into strict original_qty,settled_qty,booked,day
   from public.stock_damage_exchange_items i where i.clearance_transaction_id=x.source_ref and i.product_code=x.product_code and i.exchange_qty>i.received_qty and i.status in ('PENDING','PARTIAL');
   select coalesce(sum(s.line_value),0) into prior_value from public.stock_activity s join public.stock_damage_exchange_items i on s.source_id=i.exchange_item_id::text
   where i.clearance_transaction_id=x.source_ref and i.product_code=x.product_code and s.movement_type='DAMAGE_EXCHANGE_RECEIVE';
   if round(x.settled_basis_usd,2) is distinct from prior_value then raise exception 'Historical exchange receipt value mismatch';end if;
  elsif x.kind='WRITEOFF' then
   select a.qty,0,round(coalesce(a.line_value,a.qty*coalesce(a.unit_cost,0)),2),a.activity_date
   into strict original_qty,settled_qty,booked,day from public.stock_activity a
   where a.transaction_id=x.source_ref and a.product_code=x.product_code and a.movement_type='DAMAGE_CLEAR' and a.damage_clearance_type='DEDUCT_AS_COST'
   and not exists(select 1 from public.stock_damage_inventory_writeoffs w where w.clearance_transaction_id=a.transaction_id);
  else
   select i.recovery_qty,0,i.recovery_value,i.clearance_date,i.recovered_amount_usd into strict original_qty,settled_qty,booked,day,paid
   from public.stock_damage_recovery_items i where i.clearance_transaction_id=x.source_ref and i.product_code=x.product_code and i.recovery_value>i.recovered_amount_usd;
   select coalesce(sum(p.payment_amount_usd),0) into prior_value from public.stock_damage_recovery_payments p join public.stock_damage_recovery_items i using(recovery_item_id)
   where i.clearance_transaction_id=x.source_ref and i.product_code=x.product_code;
   if prior_value is distinct from paid or x.settled_basis_usd<>round(x.original_value_usd*paid/booked,6) then raise exception 'Historical recovery payment basis mismatch';end if;
  end if;
  if day is null or day>=p_cutover or booked is null or round(x.original_value_usd,2) is distinct from booked
  or original_qty is null or original_qty<=0 or settled_qty<0 or settled_qty>=original_qty
  or (x.kind='RECOVERY' and x.original_value_usd<=x.settled_basis_usd)
  or (settled_qty=0 and paid=0 and x.settled_basis_usd<>0)
  then raise exception 'Historical obligation date, quantity or booked value mismatch';end if;
  oid:=jsonb_build_array('opening',x.kind,x.source_ref,x.product_code)::text;
  insert into bb_inventory_v2.advanced_document values(oid,case when x.kind='BORROW' then 'BORROW' else 'DAMAGE_CLAIM' end,
   jsonb_build_object('openingSnapshot',p_snapshot,'evidenceRef',x.evidence_ref),day,x.original_value_usd);
  insert into bb_inventory_v2.obligation(obligation_id,kind,product_code,qty,value_usd,source_ref,opening_ref,opening_settled_qty,opening_settled_basis,opening_paid_usd)
   values(oid,x.kind,x.product_code,original_qty,x.original_value_usd,x.source_ref,p_snapshot,settled_qty,x.settled_basis_usd,paid);
 end loop;
 if exists(select 1 from (
   select 'BORROW' kind,borrow_id source_ref,product_code from public.stock_customer_borrow_items where borrowed_qty>cleared_qty
   union all select 'EXCHANGE',clearance_transaction_id,product_code from public.stock_damage_exchange_items where exchange_qty>received_qty and status in ('PENDING','PARTIAL')
   union all select 'RECOVERY',clearance_transaction_id,product_code from public.stock_damage_recovery_items where recovery_value>recovered_amount_usd
   union all select 'WRITEOFF',a.transaction_id,a.product_code from public.stock_activity a where a.movement_type='DAMAGE_CLEAR' and a.damage_clearance_type='DEDUCT_AS_COST' and not exists(select 1 from public.stock_damage_inventory_writeoffs w where w.clearance_transaction_id=a.transaction_id)
 ) v where not exists(select 1 from bb_inventory_v2.obligation o where o.kind=v.kind and o.source_ref=v.source_ref and o.product_code=v.product_code and o.opening_ref=p_snapshot))
 then raise exception 'Unapproved historical outstanding obligation';end if;
 -- Warehouse damaged inventory must be attributable to actual remaining
 -- receipt rows. Multiple real expiry parts can refer to the same row.
 for x in select * from jsonb_to_recordset(p_damage) as j(source_transaction text,scope_key text,pool_key text,expiry_date date,qty numeric,evidence_ref text) loop
  select * into strict src_row from public.stock_activity where transaction_id=x.source_transaction and movement_type='STOCK_DAMAGE' and to_bucket='DAMAGED' and activity_date<p_cutover;
  if x.scope_key is distinct from 'D:'||coalesce(src_row.to_location_code,src_row.location_code)
  or x.qty is null or x.qty<=0 or x.qty<>round(x.qty,6)
  or nullif(btrim(x.evidence_ref),'') is null or (x.expiry_date is not null and not isfinite(x.expiry_date))
  or not exists(select 1 from bb_inventory_v2.lot l where l.product_code=src_row.product_code and l.pool_key=x.pool_key and l.scope_key=x.scope_key and l.expiry_key=coalesce(x.expiry_date,'infinity'::date))
  then raise exception 'Invalid approved damaged receipt attribution';end if;
  insert into bb_inventory_v2.damage_receipt_part(source_transaction,source_movement,product_code,receipt_day,scope_key,pool_key,expiry_key,qty,approval_ref)
  values(src_row.transaction_id,src_row.movement_id,src_row.product_code,src_row.activity_date,x.scope_key,x.pool_key,coalesce(x.expiry_date,'infinity'::date),x.qty,x.evidence_ref);
 end loop;
 if exists(select 1 from public.stock_activity a
 left join(select damage_transaction_id,sum(allocated_qty) qty from public.stock_damage_clear_allocations group by 1) c on c.damage_transaction_id=a.transaction_id
 left join(select source_transaction,sum(qty) qty from bb_inventory_v2.damage_receipt_part group by 1) d on d.source_transaction=a.transaction_id
 where a.movement_type='STOCK_DAMAGE' and a.to_bucket='DAMAGED' and a.qty-coalesce(c.qty,0)<>coalesce(d.qty,0))
 then raise exception 'Damage receipt remaining quantity mismatch';end if;
 if exists(select 1 from bb_inventory_v2.lot l where l.scope_key like 'D:%' and l.scope_key not like 'D:HELD:%'
 and l.qty<>(select coalesce(sum(d.qty),0) from bb_inventory_v2.damage_receipt_part d where d.product_code=l.product_code and d.pool_key=l.pool_key and d.scope_key=l.scope_key and d.expiry_key=l.expiry_key))
 then raise exception 'Damaged stock opening lot is not fully attributed';end if;
 -- Held pool attribution is one report per SKU/pool and covers each dated
 -- physical lot. Original report balances are not changed until real receipt.
 for x in select * from jsonb_to_recordset(p_held) as j(report_id bigint,pool_key text,evidence_ref text) loop
  select * into strict src_row from public.bb_batch_damage_reports where report_id=x.report_id and reported_qty>received_qty;
  if nullif(btrim(x.evidence_ref),'') is null or not exists(select 1 from bb_inventory_v2.lot l where l.product_code=src_row.product_code and l.pool_key=x.pool_key and l.scope_key='D:HELD:'||src_row.batch_id and l.qty>0)
   or exists(select 1 from bb_inventory_v2.lot l where l.product_code=src_row.product_code and l.pool_key=x.pool_key and l.scope_key<>'D:HELD:'||src_row.batch_id and l.qty>0)
  then raise exception 'Invalid held damage opening attribution';end if;
  insert into bb_inventory_v2.opening_held_pool values(src_row.report_id,src_row.product_code,x.pool_key);
 end loop;
 if exists(select 1 from public.bb_batch_damage_reports r where r.reported_qty>r.received_qty
 and r.reported_qty-r.received_qty<>(select coalesce(sum(l.qty),0) from bb_inventory_v2.opening_held_pool h join bb_inventory_v2.lot l using(product_code,pool_key) where h.report_id=r.report_id and l.scope_key='D:HELD:'||r.batch_id))
 or exists(select 1 from bb_inventory_v2.lot l where l.scope_key like 'D:HELD:%' and l.qty>0 and not exists(select 1 from bb_inventory_v2.opening_held_pool h where h.product_code=l.product_code and h.pool_key=l.pool_key))
 then raise exception 'Held damage opening balance incomplete';end if;
 perform bb_inventory_v2.assert_balanced();
 insert into bb_inventory_v2.opening_approval values(p_snapshot,jsonb_build_object('approvalRef',p_approval_ref,'cutover',p_cutover,'pools',p_pools,'lots',p_lots,'legacySaleBasis',p_legacy,'obligations',p_obligations,'damage',p_damage,'held',p_held),clock_timestamp());
 return jsonb_build_object('enabled',false,'snapshotRef',p_snapshot,'poolCount',(select count(*) from bb_inventory_v2.pool),'obligations',(select count(*) from bb_inventory_v2.obligation),'damagedParts',(select count(*) from bb_inventory_v2.damage_receipt_part),'heldPools',(select count(*) from bb_inventory_v2.opening_held_pool));
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
