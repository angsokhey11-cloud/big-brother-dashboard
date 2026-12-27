-- Candidate: purchase receipt cost provenance and immutable adjustments.
-- Install before opening seed/activation; never backfill unverified provenance.
begin;
create table bb_inventory_v2.receipt_share (
 receipt_event_id text references bb_inventory_v2.event,
 product_code text not null,
 pool_key text not null,
 weight numeric not null check(weight>=0),
 primary key(receipt_event_id,pool_key),
 foreign key(product_code,pool_key) references bb_inventory_v2.pool
);
create index on bb_inventory_v2.receipt_share(product_code,pool_key) where weight>0;
create table bb_inventory_v2.receipt_event_share (
 event_id text references bb_inventory_v2.event,
 receipt_event_id text references bb_inventory_v2.event,
 weight numeric not null check(weight>0),
 primary key(event_id,receipt_event_id)
);
create table bb_inventory_v2.purchase_cost_adjustment (
 adjustment_id bigint generated always as identity primary key,
 receipt_event_id text not null references bb_inventory_v2.event,
 purchase_item_id text not null,
 product_code text not null,
 business_date date not null,
 posted_at timestamptz not null default clock_timestamp(),
 actor_id uuid not null,
 previous_value_usd numeric(24,6) not null check(previous_value_usd>=0),
 revised_value_usd numeric(24,6) not null check(revised_value_usd>=0),
 inventory_delta_usd numeric(24,6) not null,
 variance_usd numeric(24,6) not null,
 pool_allocations jsonb not null,
 check(revised_value_usd-previous_value_usd=inventory_delta_usd+variance_usd)
);
create index on bb_inventory_v2.purchase_cost_adjustment(receipt_event_id,adjustment_id);
create index on bb_inventory_v2.purchase_cost_adjustment(business_date);
alter table bb_inventory_v2.receipt_share enable row level security;
alter table bb_inventory_v2.receipt_event_share enable row level security;
alter table bb_inventory_v2.purchase_cost_adjustment enable row level security;
revoke all on bb_inventory_v2.receipt_share,bb_inventory_v2.receipt_event_share,bb_inventory_v2.purchase_cost_adjustment from public,anon,authenticated;
create trigger immutable_purchase_cost_adjustment before update or delete on bb_inventory_v2.purchase_cost_adjustment
 for each row execute function bb_inventory_v2.protect_event();
create trigger immutable_receipt_event_share before update or delete on bb_inventory_v2.receipt_event_share
 for each row execute function bb_inventory_v2.protect_event();

-- Quantity-equivalent receipt shares implement proportional attribution in
-- the moving-average pool. They are not FEFO physical lots or individual cost
-- layers. Opening quantities and free/loan/claim sources have no purchase share.
create function bb_inventory_v2.track_receipt_share() returns trigger
language plpgsql security invoker set search_path='' as $$
declare s record; pre_qty numeric; moved numeric; prior numeric; total_returned numeric;
begin
 if new.kind='PURCHASE_RECEIPT' then
  insert into bb_inventory_v2.receipt_share values(new.event_id,new.product_code,new.target_pool,new.qty);
 elsif new.kind='SALE_REVERSAL' then
  select coalesce(sum(qty),0) into total_returned from bb_inventory_v2.event where original_sale_id=new.original_sale_id;
  for s in select r.*, e.qty original_qty from bb_inventory_v2.receipt_event_share r
   join bb_inventory_v2.event e on e.event_id=r.event_id where r.event_id=new.original_sale_id
  loop
   select coalesce(sum(r.weight),0) into prior from bb_inventory_v2.receipt_event_share r
    join bb_inventory_v2.event e on e.event_id=r.event_id
    where e.original_sale_id=new.original_sale_id and r.receipt_event_id=s.receipt_event_id and e.event_id<>new.event_id;
   moved:=greatest(0,case when total_returned=s.original_qty then s.weight-prior
    else round(s.weight*total_returned/s.original_qty,18)-prior end);
   if moved>0 then
    insert into bb_inventory_v2.receipt_event_share values(new.event_id,s.receipt_event_id,moved);
    insert into bb_inventory_v2.receipt_share values(s.receipt_event_id,new.product_code,new.target_pool,moved)
     on conflict(receipt_event_id,pool_key) do update set weight=bb_inventory_v2.receipt_share.weight+excluded.weight;
   end if;
  end loop;
 elsif new.source_pool is not null and new.source_pool is distinct from new.target_pool then
  select qty+new.qty into strict pre_qty from bb_inventory_v2.pool
   where product_code=new.product_code and pool_key=new.source_pool;
  for s in select * from bb_inventory_v2.receipt_share
    where product_code=new.product_code and pool_key=new.source_pool and weight>0 order by receipt_event_id for update
  loop
   moved:=case when pre_qty=new.qty then s.weight else least(s.weight,round(s.weight*new.qty/pre_qty,18)) end;
   if moved=0 then continue;end if;
   update bb_inventory_v2.receipt_share set weight=weight-moved where receipt_event_id=s.receipt_event_id and pool_key=s.pool_key;
   insert into bb_inventory_v2.receipt_event_share values(new.event_id,s.receipt_event_id,moved);
   if new.target_pool is not null then
    insert into bb_inventory_v2.receipt_share values(s.receipt_event_id,new.product_code,new.target_pool,moved)
     on conflict(receipt_event_id,pool_key) do update set weight=bb_inventory_v2.receipt_share.weight+excluded.weight;
   end if;
  end loop;
 end if;
 if exists(select 1 from bb_inventory_v2.receipt_share r join bb_inventory_v2.event e on e.event_id=r.receipt_event_id
   where r.product_code=new.product_code group by r.receipt_event_id,e.qty having sum(r.weight)>e.qty+0.000000000001)
  or exists(select 1 from bb_inventory_v2.receipt_share r join bb_inventory_v2.pool p using(product_code,pool_key)
   where r.product_code=new.product_code group by r.pool_key,p.qty having sum(r.weight)>p.qty+0.000000000001)
 then raise exception 'Purchase attribution exceeds inventory or original receipt';end if;
 return new;
end $$;
do $$begin
 if exists(select 1 from bb_inventory_v2.event) or (select enabled from bb_inventory_v2.control) then
  raise exception 'Receipt provenance must be installed before V2 posting';
 end if;
end $$;
create trigger track_purchase_receipt_share after insert on bb_inventory_v2.event
 for each row execute function bb_inventory_v2.track_receipt_share();

create function bb_inventory_v2.correct_purchase_receipt(p_event text,p_item text,p_new_value numeric,p_day date,p_actor uuid)
returns void language plpgsql security invoker set search_path='' as $$
declare e bb_inventory_v2.event%rowtype; c bb_inventory_v2.control%rowtype;
 prev numeric; delta numeric; running numeric:=0; allocated numeric:=0; part numeric; proposed numeric;
 a jsonb:='[]'; s record;
begin
 select * into strict c from bb_inventory_v2.control where singleton for share;
 if not c.enabled or p_day is null or p_day<c.cutover or (c.locked_through is not null and p_day<=c.locked_through)
  or p_actor is null or p_new_value is null or p_new_value<0 or p_new_value<>round(p_new_value,6)
  or nullif(p_item,'') is null then raise exception 'Invalid purchase correction';end if;
 select * into strict e from bb_inventory_v2.event where event_id=p_event;
 if e.kind<>'PURCHASE_RECEIPT' or p_day<e.business_date or not exists(select 1 from bb_inventory_v2.receipt_share where receipt_event_id=e.event_id) then
  raise exception 'Purchase receipt provenance is unavailable';end if;
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||e.product_code,0));
 select revised_value_usd into prev from bb_inventory_v2.purchase_cost_adjustment where receipt_event_id=p_event order by adjustment_id desc limit 1;
 prev:=coalesce(prev,e.value_usd);delta:=p_new_value-prev;
 if delta=0 then return;end if;
 for s in select * from bb_inventory_v2.receipt_share where receipt_event_id=p_event and weight>0 order by pool_key for update
 loop
  running:=least(e.qty,running+s.weight);
  -- Cumulative rounding conserves the exact signed total over all pools.
  proposed:=round(delta*running/e.qty,6);part:=proposed-allocated;allocated:=proposed;
  update bb_inventory_v2.pool set value_usd=value_usd+part
   where product_code=e.product_code and pool_key=s.pool_key and qty>0 and value_usd+part>=0;
  if not found then raise exception 'Purchase correction would make inventory value negative or has no remaining quantity';end if;
  a:=a||jsonb_build_array(jsonb_build_object('pool',s.pool_key,'retainedShare',s.weight,'inventoryDeltaUSD',part));
 end loop;
 insert into bb_inventory_v2.purchase_cost_adjustment(receipt_event_id,purchase_item_id,product_code,business_date,actor_id,previous_value_usd,revised_value_usd,inventory_delta_usd,variance_usd,pool_allocations)
 values(p_event,p_item,e.product_code,p_day,p_actor,prev,p_new_value,allocated,delta-allocated,a);
end $$;

-- Existing admin editors call before changing a line's recorded unit cost.
-- Do not invent attribution for pre-cutover receipts or opening baselines.
create function bb_inventory_v2.correct_purchase_item(p_item text,p_unit numeric)
returns void language plpgsql security invoker set search_path='' as $$
declare old_unit numeric; r record; n integer; event_id text; d date:=(now() at time zone 'Asia/Phnom_Penh')::date;
begin
 if not (select enabled from bb_inventory_v2.control where singleton) then return;end if;
 if auth.uid() is null or not public.bb_is_admin() then raise exception 'Only Admin can correct purchase cost';end if;
 select effective_unit_cost into strict old_unit from public.purchase_items where purchase_item_id=p_item for update;
 if p_unit is not distinct from old_unit then return;end if;
 if p_unit is null or p_unit<0 then raise exception 'Invalid corrected unit cost';end if;
 if exists(select 1 from public.stock_purchase_receipt_baseline where purchase_item_id=p_item and received_qty>0) then
  raise exception 'Opening receipt attribution requires a documented accounting adjustment';
 end if;
 for r in select a.transaction_id,a.qty,a.product_code from public.stock_activity a
   where a.purchase_item_id=p_item and upper(a.movement_type)='PURCHASE' order by a.transaction_id
 loop
  select count(*),min(e.event_id) into n,event_id from bb_inventory_v2.bridge_row br
   join bb_inventory_v2.bridge_event be using(bridge_key) join bb_inventory_v2.event e using(event_id)
   where br.transaction_id=r.transaction_id and e.kind='PURCHASE_RECEIPT' and e.qty=r.qty and e.product_code=r.product_code;
  if n<>1 then raise exception 'Receipt % has no verified V2 purchase attribution',r.transaction_id;end if;
  perform bb_inventory_v2.correct_purchase_receipt(event_id,p_item,round(r.qty*p_unit,6),d,auth.uid());
 end loop;
end $$;

create function bb_inventory_v2.purchase_variance_report(p_start date,p_end date)
returns jsonb language sql stable security invoker set search_path='' as $$
 select jsonb_build_object('count',count(*),'inventoryDeltaExactUSD',coalesce(sum(inventory_delta_usd),0),
  'varianceExactUSD',coalesce(sum(variance_usd),0),'varianceUSD',round(coalesce(sum(variance_usd),0),2),
  'additionalCostUSD',round(coalesce(sum(greatest(variance_usd,0)),0),2),
  'costReductionUSD',round(coalesce(sum(greatest(-variance_usd,0)),0),2),
  'entries',coalesce(jsonb_agg(jsonb_build_object('purchaseItemId',purchase_item_id,'receiptEventId',receipt_event_id,
   'date',business_date,'productCode',product_code,'previousValueUSD',previous_value_usd,'revisedValueUSD',revised_value_usd,
   'inventoryDeltaUSD',inventory_delta_usd,'varianceUSD',variance_usd,'poolAllocations',pool_allocations)
   order by adjustment_id),'[]'::jsonb))
 from bb_inventory_v2.purchase_cost_adjustment where business_date>=p_start and business_date<p_end
$$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
