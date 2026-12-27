-- Private version-aware read models. Existing authorized RPC wrappers must
-- route only V2 screens here after the approved cutover; no new API grants.
begin;
create function bb_inventory_v2.stock_scope_rows()
returns table(product_code text,scope_key text,qty numeric,value_usd numeric,average_cost numeric)
language sql stable security invoker set search_path='' as $$
 with balances as (
  select l.product_code,l.scope_key,sum(l.qty) qty,p.qty pool_qty,p.value_usd pool_value
  from bb_inventory_v2.lot l join bb_inventory_v2.pool p using(product_code,pool_key)
  where l.pool_key='GOOD' and l.qty>0 group by l.product_code,l.scope_key,p.qty,p.value_usd
 ), running as (
  select b.*,sum(b.qty) over(partition by b.product_code order by b.scope_key) cumulative_qty
  from balances b
 )
 select r.product_code,r.scope_key,r.qty,
 round(r.pool_value*r.cumulative_qty/r.pool_qty,6)-round(r.pool_value*(r.cumulative_qty-r.qty)/r.pool_qty,6),
 round(r.pool_value/r.pool_qty,6)
 from running r
$$;
create function bb_inventory_v2.stock_expiry_rows()
returns table(product_code text,scope_key text,expiry_date date,qty numeric)
language sql stable security invoker set search_path='' as $$
 select l.product_code,l.scope_key,nullif(l.expiry_key,'infinity'::date),sum(l.qty)
 from bb_inventory_v2.lot l where l.pool_key='GOOD' and l.qty>0 group by 1,2,3
$$;

-- Called only after the existing bb_flow_plan_lots location/role checks.
-- Existing bucket quantities remain technical compatibility fields while
-- V2 is in transition; only qty and lots belong in the new UI.
create function bb_inventory_v2.scope_plan(p_scope text)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare result jsonb; mismatch boolean;
begin
 if left(p_scope,2)='D:' then
  if nullif(substr(p_scope,3),'') is null or p_scope like 'D:HELD:%' then raise exception 'Invalid damaged warehouse scope';end if;
  with expiry as (
   select l.product_code, l.expiry_key,sum(l.qty) qty from bb_inventory_v2.lot l
   where l.scope_key=p_scope and l.pool_key like 'D:%' and l.qty>0 group by 1,2
  ), products as (
   select product_code,sum(qty) qty,jsonb_agg(jsonb_build_object('expiryDate',coalesce(nullif(expiry_key,'infinity'::date)::text,'unknown'),'qty',qty) order by expiry_key) lots
   from expiry group by product_code
  ) select coalesce(jsonb_object_agg(product_code,jsonb_build_object('inventoryCostVersion',2,'quantity',qty,'lots',lots)),'{}'::jsonb) into result from products;
  return result;
 end if;
 if left(p_scope,2) not in ('W:','B:') or nullif(substr(p_scope,3),'') is null then raise exception 'Invalid scope';end if;
 with compat as (
  select i.product_code,i.purchased_pending_qty_snapshot p,i.zero_cost_pending_qty_snapshot z
  from public.stock_batch_items i where left(p_scope,2)='B:' and i.batch_id=substr(p_scope,3)
  union all
  select w.product_code,w.warehouse_good,w.warehouse_zero_cost
  from public.bb_stock_product_rows_zero_cost_v1_internal() w where left(p_scope,2)='W:'
 ), canonical as (
  select l.product_code,sum(l.qty) qty,jsonb_agg(jsonb_build_object('expiryDate',coalesce(nullif(l.expiry_key,'infinity'::date)::text,'unknown'),'qty',l.qty) order by l.expiry_key) lots
  from bb_inventory_v2.lot l where l.pool_key='GOOD' and l.scope_key=p_scope and l.qty>0 group by l.product_code
 ), merged as (
  select coalesce(c.product_code,v.product_code) code,coalesce(c.p,0) p,coalesce(c.z,0) z,coalesce(v.qty,0) qty,coalesce(v.lots,'[]'::jsonb) lots
  from compat c full join canonical v using(product_code)
 )
 select coalesce(bool_or(m.p<0 or m.z<0 or m.p+m.z<>m.qty),false),
 coalesce(jsonb_object_agg(m.code,jsonb_build_object('inventoryCostVersion',2,'quantity',m.qty,'purchased',m.p,'zero',m.z,'lots',m.lots)) filter(where m.qty>0),'{}'::jsonb)
 into mismatch,result from merged m;
 if mismatch then raise exception 'Compatibility stock differs from unified physical balance for %',p_scope;end if;
 return result;
end $$;

-- Compatibility split is generated SERVER-SIDE for old stock writers.
-- Never let the operator select cost source for a V2 transaction. This
-- split only maintains old counters; it has no bearing on V2 valuation.
create function bb_inventory_v2.unified_flow_payload(p_payload jsonb,p_scope text)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare plan jsonb:=bb_inventory_v2.scope_plan(p_scope); items jsonb:='[]'; item jsonb;
 code text; q numeric; legacy_zero numeric; legacy_paid numeric; used jsonb:='{}'; used_p numeric; used_z numeric;
begin
 if jsonb_typeof(p_payload->'items') is distinct from 'array' then raise exception 'Unified quantity items required';end if;
 for item in select value from jsonb_array_elements(p_payload->'items') loop
  code:=nullif(item->>'productCode','');q:=(item->>'qty')::numeric;
  if code is null or q is null or q<=0 or q<>round(q,6) or not (plan ? code) then raise exception 'Invalid unified stock quantity';end if;
  used_p:=coalesce((used->code->>'p')::numeric,0);used_z:=coalesce((used->code->>'z')::numeric,0);
  legacy_zero:=least(q,greatest((plan->code->>'zero')::numeric-used_z,0));
  legacy_paid:=q-legacy_zero;
  if used_p+legacy_paid>(plan->code->>'purchased')::numeric then raise exception 'Insufficient unified stock for %',code;end if;
  used:=jsonb_set(used,array[code],jsonb_build_object('p',used_p+legacy_paid,'z',used_z+legacy_zero),true);
  items:=items||jsonb_build_array((item-array['purchaseQty','purchasedQty','zeroCostQty','stockSource','costSource'])||
   jsonb_build_object('purchasedQty',legacy_paid,'zeroCostQty',legacy_zero));
 end loop;
 return p_payload||jsonb_build_object('items',items,'inventoryCostVersion',2);
end $$;

-- Report values stay precise. The application rounds only at display time.
-- Explicit period version avoids using December's periodic cost for a
-- January transaction and avoids restating a historical monthly report.
create function bb_inventory_v2.report_cogs(p_start date,p_end date,p_period text)
returns table(period_start date,location_code text,product_code text,gross_sold_qty numeric,return_qty numeric,net_qty numeric,cogs_usd numeric,sale_average_cost numeric,cost_method text)
language plpgsql stable security invoker set search_path='' as $$
declare cfg bb_inventory_v2.control%rowtype; legacy_end date; v2_start date; m date;
begin
 if p_start is null or p_end is null or not isfinite(p_start) or not isfinite(p_end) or p_start>=p_end or p_period not in ('day','month') or p_period is null
 then raise exception 'Invalid reporting period';end if;
 if p_period='month' and (extract(day from p_start)<>1 or extract(day from p_end)<>1) then raise exception 'Monthly reports need complete calendar months';end if;
 select * into cfg from bb_inventory_v2.control where singleton;
 if cfg.enabled and extract(day from cfg.cutover)<>1 then raise exception 'Accounting cutover must be first day of a month';end if;
 legacy_end:=case when cfg.enabled then least(p_end,cfg.cutover) else p_end end;
 if p_start<legacy_end then
   if p_period='day' then
     return query select x.report_date,x.location_code,x.product_code,x.total_sold_qty_gross,x.total_return_qty,x.total_sold_qty,x.cogs_usd,
       case when x.total_sold_qty>0 then round(x.cogs_usd/x.total_sold_qty,6) end,'legacy_daily_snapshot'::text
     from public.bb_cogs_period_rows_internal(p_start,legacy_end) x;
   else
     for m in select generate_series(p_start::timestamp,(legacy_end-1)::timestamp,interval '1 month')::date loop
       return query select m,x.location_code,x.product_code,x.total_sold_qty_gross,x.total_return_qty,x.total_sold_qty,x.cogs_usd,
         case when x.total_sold_qty>0 then round(x.cogs_usd/x.total_sold_qty,6) end,'legacy_monthly_periodic'::text
       from public.bb_cogs_monthly_rows_v2_internal(m,(m+interval '1 month')::date) x;
     end loop;
   end if;
 end if;
 if not cfg.enabled then return;end if;
 v2_start:=greatest(p_start,cfg.cutover);
 if v2_start>=p_end then return;end if;
 if exists(select 1 from bb_inventory_v2.event e where e.kind in ('SALE','SALE_REVERSAL') and e.business_date>=v2_start and e.business_date<p_end
   and not exists(select 1 from bb_inventory_v2.bridge_event b where b.event_id=e.event_id)) then raise exception 'Unlinked V2 sale cost; report blocked';end if;
 return query
 with daily as (
  select e.business_date d,g.report_location loc,e.product_code code,
   sum(case when e.kind='SALE' then e.qty else 0 end) gross,
   sum(case when e.kind='SALE_REVERSAL' then e.qty else 0 end) ret,
   sum(e.cogs_usd) cost
  from bb_inventory_v2.event e join bb_inventory_v2.bridge_event b using(event_id) join bb_inventory_v2.bridge_group g using(bridge_key)
  where e.kind in ('SALE','SALE_REVERSAL') and e.business_date>=v2_start and e.business_date<p_end
  group by 1,2,3
 ), rollup as (
  select case when p_period='day' then d.d else date_trunc('month',d.d)::date end dt,d.loc,d.code,
   sum(d.gross) gross,sum(d.ret) ret,sum(d.cost) cost from daily d group by 1,2,3
 )
 select r.dt,r.loc,r.code,r.gross,r.ret,r.gross-r.ret,r.cost,
  case when r.gross-r.ret>0 then round(r.cost/(r.gross-r.ret),6) end,'v2_moving_average'::text
 from rollup r;
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
