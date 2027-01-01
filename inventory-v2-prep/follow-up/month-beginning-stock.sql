-- Candidate only. Private month-start read model; no state mutation or API grants.
-- Roll back all events dated on/after the requested boundary from the current
-- canonical register. Posting time is deliberately irrelevant.
create or replace function bb_inventory_v2.month_beginning_stock(p_month date)
returns table(product_code text,warehouse_qty numeric,batch_qty numeric,damage_qty numeric,good_value_usd numeric,damage_value_usd numeric,total_value_usd numeric)
language plpgsql stable security invoker set search_path='' as $$
declare cfg bb_inventory_v2.control%rowtype;
begin
 select * into strict cfg from bb_inventory_v2.control where singleton;
 if p_month is null or not isfinite(p_month) or extract(day from p_month)<>1
 or not cfg.enabled or cfg.cutover is null or p_month<cfg.cutover then
  raise exception 'Beginning stock requires an active V2 month on or after cutover';
 end if;
 return query
 with later as materialized (
  select * from bb_inventory_v2.event e where e.business_date>=p_month
 ), scope_delta as (
  select e.product_code,e.source_scope scope_key,e.qty from later e where e.source_scope is not null
  union all select e.product_code,e.target_scope,-e.qty from later e where e.target_scope is not null
 ), scope_balance as (
  select s.product_code,s.scope_key,sum(s.qty) qty from (
   select l.product_code,l.scope_key,l.qty from bb_inventory_v2.lot l
   union all select d.product_code,d.scope_key,d.qty from scope_delta d
  ) s group by s.product_code,s.scope_key
 ), pool_delta as (
  select e.product_code,e.source_pool pool_key,e.value_usd from later e where e.source_pool is not null
  union all select e.product_code,e.target_pool,-e.value_usd from later e where e.target_pool is not null
  union all
  select a.product_code,j.value->>'pool',-(j.value->>'inventoryDeltaUSD')::numeric
  from bb_inventory_v2.purchase_cost_adjustment a cross join lateral jsonb_array_elements(a.pool_allocations) j
  where a.business_date>=p_month
 ), pool_balance as (
  select s.product_code,s.pool_key,sum(s.value_usd) value_usd from (
   select p.product_code,p.pool_key,p.value_usd from bb_inventory_v2.pool p
   union all select d.product_code,d.pool_key,d.value_usd from pool_delta d
  ) s group by s.product_code,s.pool_key
 ), quantities as (
  select s.product_code,coalesce(sum(s.qty) filter(where s.scope_key like 'W:%'),0) warehouse_qty,
   coalesce(sum(s.qty) filter(where s.scope_key like 'B:%'),0) batch_qty,
   coalesce(sum(s.qty) filter(where s.scope_key like 'D:%'),0) damage_qty
  from scope_balance s group by s.product_code
 ), values_by_sku as (
  select p.product_code,coalesce(sum(p.value_usd) filter(where p.pool_key='GOOD'),0) good_value_usd,
   coalesce(sum(p.value_usd) filter(where p.pool_key like 'D:%'),0) damage_value_usd
  from pool_balance p group by p.product_code
 )
 select coalesce(q.product_code,v.product_code),coalesce(q.warehouse_qty,0),coalesce(q.batch_qty,0),coalesce(q.damage_qty,0),
  coalesce(v.good_value_usd,0),coalesce(v.damage_value_usd,0),coalesce(v.good_value_usd,0)+coalesce(v.damage_value_usd,0)
 from quantities q full join values_by_sku v on q.product_code=v.product_code
 where coalesce(q.warehouse_qty,0)<>0 or coalesce(q.batch_qty,0)<>0 or coalesce(q.damage_qty,0)<>0
 or coalesce(v.good_value_usd,0)<>0 or coalesce(v.damage_value_usd,0)<>0
 order by 1;
end $$;
revoke all on function bb_inventory_v2.month_beginning_stock(date) from public,anon,authenticated;
