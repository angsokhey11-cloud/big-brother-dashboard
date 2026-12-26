-- Staged damage custody and staff allowance financial integration.
-- No production activation. Called by the private bridge or permission-
-- checked legacy RPC patch; no public function receives arbitrary cost.
begin;
create table bb_inventory_v2.allowance_expense (
 movement_id text primary key,
 expense_id text unique,
 carrying_value numeric(24,6) not null check(carrying_value>=0),
 booked_usd numeric(24,2) not null check(booked_usd=round(carrying_value,2)),
 rounding_difference numeric(24,6) generated always as (carrying_value-booked_usd) stored,
 check((booked_usd>0)=(expense_id is not null))
);
alter table bb_inventory_v2.allowance_expense enable row level security;
revoke all on bb_inventory_v2.allowance_expense from public,anon,authenticated;
create trigger allowance_expense_immutable before update or delete on bb_inventory_v2.allowance_expense
 for each row execute function bb_inventory_v2.protect_event();

-- Post before the original RPC creates its Inventory-funded expense. The
-- existing RPC still owns category/payee/status/ID and permission checks.
-- The payload is only a physical date plan; value always comes from V2.
create function bb_inventory_v2.post_allowance(p_movement text,p_items jsonb,p_actor uuid)
returns numeric language plpgsql security invoker set search_path='' as $$
declare a record; item jsonb; f jsonb; k text; scope text; q numeric; expected numeric;
 d date; n integer; total numeric:=0; ev bb_inventory_v2.event%rowtype;
begin
 if p_actor is distinct from auth.uid() or p_actor is null or public.bb_is_active_user() is not true
  or jsonb_typeof(p_items) is distinct from 'array' then raise exception 'Invalid allowance actor or plan';end if;
 if exists(select 1 from bb_inventory_v2.bridge_group g where g.movement_id=p_movement) then raise exception 'Allowance already posted';end if;
 if not exists(select 1 from public.stock_activity s where s.movement_id=p_movement) then raise exception 'Missing allowance stock history';end if;
 if exists(select 1 from public.stock_activity s where s.movement_id=p_movement and
   (s.movement_type is distinct from 'STAFF_ALLOWANCE' or s.from_bucket not in ('WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST') or s.to_bucket is distinct from 'EXTERNAL'
    or nullif(s.from_location_code,'') is null or s.qty<=0 or s.qty<>round(s.qty,6))) then raise exception 'Invalid allowance stock rows';end if;
 -- All SKUs locked in deterministic order before any date/cost preview.
 for a in select distinct s.product_code from public.stock_activity s where s.movement_id=p_movement order by 1 loop
  perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||a.product_code,0));
 end loop;
 for a in select s.product_code,min(s.activity_date) activity_date,min(s.from_location_code) loc,min(s.location_code) report_loc,sum(s.qty) qty,
    count(distinct s.from_location_code) scopes,count(distinct s.activity_date) days,count(distinct s.location_code) report_locs
   from public.stock_activity s where s.movement_id=p_movement group by s.product_code order by s.product_code
 loop
  if a.scopes<>1 or a.days<>1 or a.report_locs<>1 then raise exception 'Inconsistent allowance movement';end if;
  scope:='W:'||a.loc;k:=jsonb_build_array('allowance',p_movement,a.product_code)::text;q:=0;n:=0;
  if (select count(*) from jsonb_array_elements(p_items) j(value) where j.value->>'productCode'=a.product_code)<>1 then raise exception 'Allowance needs one plan per stock SKU';end if;
  select j.value into item from jsonb_array_elements(p_items) j(value) where j.value->>'productCode'=a.product_code;
  expected:=(item->>'qty')::numeric;
  if expected is distinct from a.qty then raise exception 'Allowance plan quantity mismatch';end if;
  insert into bb_inventory_v2.bridge_group values(k,p_movement,'STAFF_ALLOWANCE',a.product_code,a.activity_date,a.report_loc,p_actor,a.qty);
  insert into bb_inventory_v2.bridge_row select s.transaction_id,k,s.from_bucket,s.to_bucket,s.qty from public.stock_activity s where s.movement_id=p_movement and s.product_code=a.product_code;
  for f in select value from jsonb_array_elements(coalesce(item->'expiryParts',jsonb_build_array(item))) loop
   if nullif(f->>'expiryDate','') is null or (f->>'qty')::numeric is null or (f->>'qty')::numeric<=0 then raise exception 'Missing allowance expiry or qty';end if;
   d:=nullif(f->>'expiryDate','unknown')::date;
   n:=n+1; ev:=bb_inventory_v2.link_post(k,n,'STAFF_ALLOWANCE',a.product_code,a.activity_date,p_actor,(f->>'qty')::numeric,scope,null,d,null);
   q:=q+ev.qty;total:=total+ev.expense_usd;
  end loop;
  if q<>expected then raise exception 'Allowance expiry total mismatch';end if;
 end loop;
 if exists(select 1 from jsonb_array_elements(p_items) j(value) where not exists(select 1 from public.stock_activity s where s.movement_id=p_movement and s.product_code=j.value->>'productCode')) then raise exception 'Extra allowance plan product';end if;
 return total;
end $$;

create function bb_inventory_v2.verify_allowance(p_movement text,p_expense text)
returns void language plpgsql security invoker set search_path='' as $$
declare v numeric; booked numeric; cnt integer; e public.expenses%rowtype;
begin
 select sum(ev.expense_usd) into v from bb_inventory_v2.bridge_group g join bb_inventory_v2.bridge_event b using(bridge_key)
 join bb_inventory_v2.event ev using(event_id) where g.movement_id=p_movement and g.kind='STAFF_ALLOWANCE';
 if v is null then raise exception 'Allowance has no V2 cost posting';end if;
 booked:=round(v,2);
 select count(*) into cnt from public.expenses x where x.reference_no=p_movement and lower(btrim(x.category_name_snapshot))='staff allowance';
 if booked>0 then
  if cnt<>1 or nullif(p_expense,'') is null then raise exception 'Exactly one linked allowance expense required';end if;
  select * into e from public.expenses x where x.expense_id=p_expense and x.reference_no=p_movement;
  if not found or lower(btrim(e.category_name_snapshot)) is distinct from 'staff allowance'
   or e.payment_method is distinct from 'Inventory' or e.currency is distinct from 'USD' or e.exchange_rate is distinct from 1
   or e.amount is distinct from booked or e.amount_usd is distinct from booked or e.paid_amount is distinct from booked
   or e.balance is distinct from 0 or upper(e.status) is distinct from 'PAID'
  then raise exception 'Allowance accounting expense does not match carrying value';end if;
 else
  if cnt<>0 or nullif(p_expense,'') is not null then raise exception 'Zero-value allowance must not create a monetary expense';end if;
 end if;
 insert into bb_inventory_v2.allowance_expense(movement_id,expense_id,carrying_value,booked_usd)
 values(p_movement,nullif(p_expense,''),v,booked);
end $$;

-- Damage removes good inventory value into a documented cost pool instead
-- of expensing immediately. Receiving already-reported damage moves that
-- SAME pool (not a second inventory loss). A later clearance/write-off
-- adapter must resolve the original damage pool and actual expense/recovery.
create function bb_inventory_v2.process_damage(a public.stock_activity,p_actor uuid)
returns void language plpgsql security invoker set search_path='' as $$
declare k text:=jsonb_build_array('damage',a.movement_id,a.product_code)::text;
 source_scope_v2 text; dest text; q numeric; total numeric:=0; n integer:=0; f record; l record; rem numeric; take numeric;
 held_in boolean:=a.from_bucket='BATCH_DAMAGE_HELD';
 held_out boolean:=a.movement_type='BATCH_DAMAGE_REPORT';
begin
 if exists(select 1 from bb_inventory_v2.bridge_group where bridge_key=k) then return;end if;
 if held_in then
  if a.batch_id is null or nullif(a.to_location_code,'') is null then raise exception 'Missing held damage source/destination';end if;
  source_scope_v2:='D:HELD:'||a.batch_id;dest:='D:'||a.to_location_code;
 else
  source_scope_v2:=bb_inventory_v2.good_scope(a,true);
  if source_scope_v2 is null then raise exception 'Missing damage source';end if;
  if held_out then dest:='D:HELD:'||a.batch_id;
  elsif left(source_scope_v2,2)='W:' then dest:='D:'||substr(source_scope_v2,3);
  else
   -- Manual batch damage currently has no to_location_code. The authorized
   -- bb_flow_save supplies the actual warehouse in its expiry plan.
   select min(x.dst) into dest from public.bb_flow_expiry x where x.movement_id=a.movement_id and x.product_code=a.product_code;
   if dest is null or dest not like 'D:%' or dest like 'D:HELD:%' or public.bb_has_location_access(substr(dest,3)) is not true then raise exception 'Verified damage destination required';end if;
  end if;
 end if;
 if (held_out and a.to_bucket is distinct from 'BATCH_DAMAGE_HELD') or (not held_out and a.to_bucket is distinct from 'DAMAGED') then raise exception 'Invalid damage destination';end if;
 if exists(select 1 from public.stock_activity s where s.movement_id=a.movement_id and s.product_code=a.product_code and
  (s.movement_type is distinct from a.movement_type or s.activity_date is distinct from a.activity_date or s.to_bucket is distinct from a.to_bucket
   or s.qty<=0 or s.qty<>round(s.qty,6) or s.batch_id is distinct from a.batch_id or (s.from_bucket='BATCH_DAMAGE_HELD') is distinct from held_in
   or (not held_in and bb_inventory_v2.good_scope(s,true) is distinct from source_scope_v2))) then raise exception 'Inconsistent damage rows';end if;
 select sum(s.qty) into q from public.stock_activity s where s.movement_id=a.movement_id and s.product_code=a.product_code;
 insert into bb_inventory_v2.bridge_group values(k,a.movement_id,a.movement_type,a.product_code,a.activity_date,a.location_code,p_actor,q);
 insert into bb_inventory_v2.bridge_row select s.transaction_id,k,s.from_bucket,s.to_bucket,s.qty from public.stock_activity s where s.movement_id=a.movement_id and s.product_code=a.product_code;
 if exists(select 1 from public.bb_flow_expiry x where x.movement_id=a.movement_id and x.product_code=a.product_code) then
   if exists(select 1 from public.bb_flow_expiry x where x.movement_id=a.movement_id and x.product_code=a.product_code and
    (x.actor is distinct from p_actor or x.qty<=0 or x.qty is null or x.qty<>round(x.qty,6) or x.dst is distinct from dest
     or x.src is distinct from (case when held_in then null else source_scope_v2 end))) then raise exception 'Damage expiry scope mismatch';end if;
 else
   -- A report without an expiry plan may use an explicit stock-row date, or
   -- verified unknown-only stock. Never guess a dated lot for an unverified
   -- reported-damage row. New report form integration is a cutover gate.
   if exists(select 1 from public.stock_activity s where s.movement_id=a.movement_id and s.product_code=a.product_code and s.expiry_date is null)
    and exists(select 1 from bb_inventory_v2.lot z where z.product_code=a.product_code and z.scope_key=source_scope_v2 and z.qty>0 and isfinite(z.expiry_key))
    then raise exception 'Damage requires an explicit expiry allocation';end if;
 end if;
 for f in
   select x.expiry_date,x.qty from public.bb_flow_expiry x where x.movement_id=a.movement_id and x.product_code=a.product_code
   union all
   select s.expiry_date,s.qty from public.stock_activity s where s.movement_id=a.movement_id and s.product_code=a.product_code
    and not exists(select 1 from public.bb_flow_expiry x where x.movement_id=a.movement_id and x.product_code=a.product_code)
   order by 1 nulls last
 loop
   total:=total+f.qty;
   if not held_in then
    n:=n+1;perform bb_inventory_v2.link_post(k,n,'DAMAGE',a.product_code,a.activity_date,p_actor,f.qty,source_scope_v2,dest,f.expiry_date,f.expiry_date);
   else
    rem:=f.qty;
    for l in select z.pool_key,z.qty from bb_inventory_v2.lot z where z.product_code=a.product_code and z.scope_key=source_scope_v2
       and z.pool_key like 'D:%' and z.expiry_key=coalesce(f.expiry_date,'infinity'::date) and z.qty>0 order by z.pool_key
    loop
     exit when rem=0;take:=least(rem,l.qty);n:=n+1;
     perform bb_inventory_v2.link_post(k,n,'TRANSFER',a.product_code,a.activity_date,p_actor,take,source_scope_v2,dest,f.expiry_date,f.expiry_date,null,null,l.pool_key);
     rem:=rem-take;
    end loop;
    if rem<>0 then raise exception 'Received damage must match original held pool/date';end if;
   end if;
 end loop;
 if total<>q then raise exception 'Damage expiry qty mismatch';end if;
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
