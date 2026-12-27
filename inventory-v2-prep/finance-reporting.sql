-- Candidate only. Install after advanced.sql. All report reads remain private;
-- exact-source patches retain the original public RPC authorization.
begin;
create function bb_inventory_v2.is_v2_period(p_start date,p_end date)
returns boolean language plpgsql stable security invoker set search_path='' as $$
declare c bb_inventory_v2.control%rowtype;
begin
 if p_start is null or p_end is null or not isfinite(p_start) or not isfinite(p_end) or p_start>=p_end then
  raise exception 'Invalid reporting period';end if;
 select * into strict c from bb_inventory_v2.control where singleton;
 if not c.enabled then return false;end if;
 if c.cutover is null or extract(day from c.cutover)<>1 then raise exception 'Invalid accounting cutover';end if;
 if p_start<c.cutover and p_end>c.cutover then raise exception 'Report crosses inventory accounting versions';end if;
 return p_start>=c.cutover;
end $$;

-- Settlement gain = original liability basis - actual inventory carrying cost.
-- Immutable return entries themselves are the noncash accounting record.
-- Do not insert expenses or repeat the amount in sale COGS.
create function bb_inventory_v2.stock_settlement_report(p_start date,p_end date)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare result jsonb;
begin
 if not bb_inventory_v2.is_v2_period(p_start,p_end) then raise exception 'Stock Settlement is only available for V2 accounting periods';end if;
 -- Fail closed, rather than silently understate a loss from an unlinked event.
 if exists(
  select 1 from bb_inventory_v2.event e
  left join bb_inventory_v2.obligation_settlement s using(event_id)
  left join bb_inventory_v2.obligation o using(obligation_id)
  left join bb_inventory_v2.advanced_document d on d.document_id=s.document_id
  left join bb_inventory_v2.bridge_event b using(event_id)
  left join bb_inventory_v2.bridge_group g using(bridge_key)
  where e.kind='BORROW_RETURN' and e.business_date>=p_start and e.business_date<p_end
  and (s.document_id is null or o.kind is distinct from 'BORROW' or d.kind is distinct from 'BORROW_RETURN'
   or d.business_date is distinct from e.business_date or d.value_usd is distinct from e.value_usd
   or s.qty is distinct from e.qty or s.actual_usd is distinct from e.value_usd
   or s.expense_id is not null or e.product_code is distinct from o.product_code
   or g.kind is distinct from 'CUSTOMER_BORROW_CLEAR' or g.business_date is distinct from e.business_date
   or g.product_code is distinct from e.product_code)
 ) or exists(
  select 1 from bb_inventory_v2.obligation_settlement s
  join bb_inventory_v2.obligation o using(obligation_id)
  join bb_inventory_v2.advanced_document d on d.document_id=s.document_id
  left join bb_inventory_v2.event e using(event_id)
  where o.kind='BORROW' and d.business_date>=p_start and d.business_date<p_end
  and (e.kind is distinct from 'BORROW_RETURN' or e.business_date is distinct from d.business_date)
 ) then raise exception 'Unlinked or invalid Stock Loan Return; settlement report blocked';end if;
 with entries as (
  select d.business_date,e.event_id,g.movement_id,g.report_location,o.source_ref loan_id,
   o.product_code,s.qty,s.basis_usd,s.actual_usd,-s.difference_usd net,
   greatest(-s.difference_usd,0) gain,greatest(s.difference_usd,0) loss
  from bb_inventory_v2.obligation_settlement s
  join bb_inventory_v2.obligation o using(obligation_id)
  join bb_inventory_v2.advanced_document d on d.document_id=s.document_id
  join bb_inventory_v2.event e using(event_id)
  join bb_inventory_v2.bridge_event b using(event_id)
  join bb_inventory_v2.bridge_group g using(bridge_key)
  where o.kind='BORROW' and d.business_date>=p_start and d.business_date<p_end
 ), totals as (
  select count(distinct movement_id) return_count,count(*) part_count,coalesce(sum(qty),0) qty,
  coalesce(sum(basis_usd),0) basis,coalesce(sum(actual_usd),0) actual,
  coalesce(sum(gain),0) gain,coalesce(sum(loss),0) loss,coalesce(sum(net),0) net
  from entries
 )
 select jsonb_build_object(
  'returnCount',t.return_count,'partCount',t.part_count,'quantity',t.qty,
  'originalBasisExactUSD',t.basis,'returnCarryingExactUSD',t.actual,
  'gainExactUSD',t.gain,'lossExactUSD',t.loss,'netExactUSD',t.net,
  'gainUSD',round(t.gain,2),'lossUSD',round(t.loss,2),'netUSD',round(t.net,2),
  'displayRoundingUSD',round(t.net,2)-round(t.gain,2)+round(t.loss,2),
  'entries',coalesce((select jsonb_agg(jsonb_build_object(
   'date',e.business_date::text,'eventId',e.event_id,'movementId',e.movement_id,
   'loanId',e.loan_id,'locationCode',e.report_location,'productCode',e.product_code,
   'qty',e.qty,'originalBasisUSD',e.basis_usd,'returnCarryingUSD',e.actual_usd,
   'gainUSD',e.gain,'lossUSD',e.loss,'netUSD',e.net
  ) order by e.business_date,e.movement_id,e.event_id) from entries e),'[]'::jsonb),
  'treatment','NONCASH_OPERATING_GAIN_LOSS_OUTSIDE_SALES_COGS'
 ) into result from totals t;
 return result;
end $$;

-- New V2 report DTO. Do not pretend unified units are "purchased" units or
-- emit fabricated monthly purchase bases. Legacy dates keep the original DTO.
create function bb_inventory_v2.cogs_report_json(p_start date,p_end date,p_period text)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare result jsonb;
begin
 if not bb_inventory_v2.is_v2_period(p_start,p_end) then raise exception 'V2 COGS period required';end if;
 if p_period not in ('day','month') or p_period is null
   or (p_period='day' and p_end<>p_start+1)
   or (p_period='month' and (extract(day from p_start)<>1 or p_end<>(p_start+interval '1 month')::date))
 then raise exception 'Invalid COGS report interval';end if;
 if exists(select 1 from bb_inventory_v2.event e
  left join bb_inventory_v2.bridge_event b using(event_id) left join bb_inventory_v2.bridge_group g using(bridge_key)
  where e.kind in ('SALE','SALE_REVERSAL') and e.business_date>=p_start and e.business_date<p_end
  and (g.business_date is distinct from e.business_date or g.product_code is distinct from e.product_code))
 then raise exception 'Unlinked or invalid V2 sale cost; report blocked';end if;
 with daily as materialized (
  select * from bb_inventory_v2.report_cogs(p_start,p_end,'day')
 ), products as (
  select d.location_code,d.product_code,coalesce(p.product_name,d.product_code) product_name,
   coalesce(p.unit,'') unit,sum(d.gross_sold_qty) gross,sum(d.return_qty) ret,
   sum(d.net_qty) net,sum(d.cogs_usd) cost
  from daily d left join public.products p using(product_code)
  group by d.location_code,d.product_code,p.product_name,p.unit
 ), locations as (
  select p.location_code,coalesce(l.location_name,p.location_code) loc_name,sum(p.gross) gross,
   sum(p.ret) ret,sum(p.net) net,sum(p.cost) cost
  from products p left join public.locations l using(location_code)
  group by p.location_code,l.location_name
 ), days as (
  select d.period_start,sum(d.gross_sold_qty) gross,sum(d.return_qty) ret,
   sum(d.net_qty) net,sum(d.cogs_usd) cost from daily d group by d.period_start
 ), totals as (
  select count(*) product_count,count(distinct location_code) location_count,
   coalesce(sum(gross),0) gross,coalesce(sum(ret),0) ret,coalesce(sum(net),0) net,
   coalesce(sum(cost),0) cost from products
 )
 select jsonb_build_object(
  'success',true,'version',case p_period when 'day' then 'DAILY-COGS-UNIFIED-V2' else 'MONTHLY-COGS-UNIFIED-V2' end,
  'inventoryCostVersion',2,'costMethod','v2_moving_average','currency','USD',
  'reportDate',p_start::text,'year',extract(year from p_start),'month',extract(month from p_start),
  'periodStart',p_start::text,'periodEndExclusive',p_end::text,
  'periodLabel',to_char(p_start,case p_period when 'day' then 'DD-Mon-YYYY' else 'FMMonth YYYY' end),
  'generatedAt',to_char(current_timestamp at time zone 'Asia/Phnom_Penh','YYYY-MM-DD HH24:MI:SS'),
  'valuationRule','SUM_OF_SIGNED_POSTED_SALE_COSTS','groupingRule','DATE_LOCATION_SKU',
  'locationCount',t.location_count,'productRowCount',t.product_count,
  'totals',jsonb_build_object('totalSoldQtyGross',t.gross,'totalReturnQty',t.ret,'totalSoldQty',t.net,
   'totalCOGSExactUSD',t.cost,case p_period when 'day' then 'dailyCOGSUSD' else 'totalMonthlyCOGSUSD' end,round(t.cost,2)),
  'locations',coalesce((select jsonb_agg(jsonb_build_object(
   'locationCode',l.location_code,'locationName',l.loc_name,'totalSoldQtyGross',l.gross,
   'totalReturnQty',l.ret,'totalSoldQty',l.net,'locationCOGSUSD',l.cost,
   'products',(select jsonb_agg(jsonb_build_object('sku',p.product_code,'productCode',p.product_code,
    'productName',p.product_name,'unit',p.unit,'totalSoldQtyGross',p.gross,'totalReturnQty',p.ret,
    'totalSoldQty',p.net,'saleAverageCostUSD',case when p.net>0 then round(p.cost/p.net,6) end,
    'totalCOGSUSD',p.cost,'costStatus','OK') order by p.product_name,p.product_code)
    from products p where p.location_code=l.location_code)
  ) order by l.loc_name,l.location_code) from locations l),'[]'::jsonb),
  'dailyTotals',coalesce((select jsonb_agg(jsonb_build_object('date',d.period_start::text,'totalSoldQtyGross',d.gross,
   'totalReturnQty',d.ret,'totalSoldQty',d.net,'dailyCOGSUSD',d.cost) order by d.period_start) from days d),'[]'::jsonb),
  'dataQuality',jsonb_build_object('hasIssues',false)
 ) into result from totals t;
 return result;
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
