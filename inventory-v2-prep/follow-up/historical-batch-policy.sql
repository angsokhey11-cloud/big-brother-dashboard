-- Rehearsal-only historical batch sale policy. The old date gate stays in
-- force unless a reviewed historical baseline and explicit opt-in exist.
begin;
alter table bb_inventory_v2.control drop constraint control_check1;
alter table bb_inventory_v2.control add constraint control_manual_lock_valid check(locked_through is null or isfinite(locked_through));
create table bb_inventory_v2.historical_batch_policy(
 snapshot_ref text primary key references bb_inventory_v2.historical_cogs_manifest,
 approved_at timestamptz not null default clock_timestamp(),
 approval_ref text not null check(btrim(approval_ref)<>'')
);
alter table bb_inventory_v2.historical_batch_policy enable row level security;
revoke all on bb_inventory_v2.historical_batch_policy from public,anon,authenticated;
create trigger historical_batch_policy_immutable before update or delete on bb_inventory_v2.historical_batch_policy for each row execute function bb_inventory_v2.protect_event();

create function bb_inventory_v2.prepare_historical_batch_policy(p_snapshot text,p_approval text)
returns void language plpgsql security invoker set search_path='' as $$
begin
 lock table bb_inventory_v2.control in access exclusive mode;
 if not exists(select from bb_inventory_v2.control c join bb_inventory_v2.historical_cogs_manifest h on h.snapshot_ref=c.snapshot_ref and h.cutoff=c.cutover
 where c.singleton and not c.enabled and c.snapshot_ref=p_snapshot and c.locked_through=c.cutover-1)
 or not exists(select from bb_inventory_v2.opening_approval where snapshot_ref=p_snapshot)
 or exists(select from bb_inventory_v2.event)
 then raise exception 'Historical policy requires approved disabled seeded opening and COGS archive';end if;
 insert into bb_inventory_v2.historical_batch_policy(snapshot_ref,approval_ref) values(p_snapshot,p_approval);
 -- No automatically locked months: only an explicit accounting lock.
 update bb_inventory_v2.control set locked_through=null where singleton;
end $$;
create function bb_inventory_v2.historical_report_period(p_start date,p_end date)
returns boolean language sql stable security invoker set search_path='' as $$
 select exists(select from bb_inventory_v2.control c join bb_inventory_v2.historical_batch_policy b on b.snapshot_ref=c.snapshot_ref
 join bb_inventory_v2.historical_cogs_manifest h on h.snapshot_ref=b.snapshot_ref
 where c.singleton and c.enabled and p_start>=h.first_month and p_end<=h.cutoff and p_start<p_end)
$$;
create function bb_inventory_v2.historical_batch_day(p_day date)
returns boolean language sql stable security invoker set search_path='' as $$
 select bb_inventory_v2.historical_report_period(p_day,p_day+1) and exists(select from bb_inventory_v2.control c where c.singleton and (c.locked_through is null or p_day>c.locked_through))
$$;

create function bb_inventory_v2.historical_cogs_combined(p_start date,p_end date,p_period text)
returns table(period_start date,location_code text,product_code text,gross_sold_qty numeric,return_qty numeric,net_qty numeric,cogs_usd numeric,sale_average_cost numeric,cost_method text)
language plpgsql stable security invoker set search_path='' as $$
begin
 if not bb_inventory_v2.historical_report_period(p_start,p_end) or p_period not in ('day','month') then raise exception 'Historical COGS range not archived';end if;
 if exists(select from bb_inventory_v2.event e where e.business_date>=p_start and e.business_date<p_end and e.kind in ('SALE','SALE_REVERSAL') and not exists(
  select from bb_inventory_v2.bridge_event b join bb_inventory_v2.bridge_group g using(bridge_key) where b.event_id=e.event_id and g.business_date=e.business_date and g.product_code=e.product_code
 )) then raise exception 'Unlinked historical V2 sale cost';end if;
 return query with all_rows as (
  select r.report_date d,r.location_code loc,r.product_code code,r.gross_qty gross,r.return_qty ret,r.net_qty net,r.cogs_usd cost
  from bb_inventory_v2.historical_cogs_row r join bb_inventory_v2.control c on c.snapshot_ref=r.snapshot_ref
  where c.singleton and r.method=case when p_period='month' then 'monthly_daily' else 'daily' end and r.report_date>=p_start and r.report_date<p_end
  union all
  select e.business_date,g.report_location,e.product_code,
   case when e.kind='SALE' then e.qty else 0 end,case when e.kind='SALE_REVERSAL' then e.qty else 0 end,
   case when e.kind='SALE' then e.qty else -e.qty end,e.cogs_usd
  from bb_inventory_v2.event e join bb_inventory_v2.bridge_event b using(event_id) join bb_inventory_v2.bridge_group g using(bridge_key)
  where e.kind in ('SALE','SALE_REVERSAL') and e.business_date>=p_start and e.business_date<p_end
 ), rolled as(select a.d,a.loc,a.code,sum(a.gross) gross,sum(a.ret) ret,sum(a.net) net,sum(a.cost) cost from all_rows a group by 1,2,3)
 select r.d,r.loc,r.code,r.gross,r.ret,r.net,r.cost,case when r.net>0 then round(r.cost/r.net,6) end,'legacy_preserved_plus_v2_late_sales'::text from rolled r;
end $$;

-- Change only the exact guarded writer branches. Direct sale and all other
-- pre-cutover movement types remain locked. The actual date, not posting
-- timestamp, flows into the immutable event and report.
do $patch$
declare d text; old text; replacement text;
begin
 d:=pg_get_functiondef('bb_inventory_v2.post(text,text,text,date,text,text,numeric,text,text,date,date,numeric,text,text)'::regprocedure);
 old:='p_day<cfg.cutover or (cfg.locked_through is not null and p_day<=cfg.locked_through)';
 replacement:='(p_day<cfg.cutover and not (p_kind=''SALE'' and p_from like ''B:%'' and bb_inventory_v2.historical_batch_day(p_day))) or (cfg.locked_through is not null and p_day<=cfg.locked_through)';
 if strpos(d,old)=0 then raise exception 'Canonical date guard changed';end if;execute replace(d,old,replacement);
 d:=pg_get_functiondef('bb_inventory_v2.process_legacy(public.stock_activity,uuid)'::regprocedure);
 old:='a.activity_date<(select cutover from bb_inventory_v2.control where singleton)';
 replacement:='(a.activity_date<(select cutover from bb_inventory_v2.control where singleton) and not (a.movement_type=''BATCH_SALE'' and bb_inventory_v2.historical_batch_day(a.activity_date)))';
 if strpos(d,old)=0 then raise exception 'Bridge date guard changed';end if;execute replace(d,old,replacement);
 d:=pg_get_functiondef('public.bb_sales_save_invoice_bundle_core_v1(jsonb,jsonb)'::regprocedure);
 old:='v_invoice_date<c.cutover or v_invoice_date<=c.locked_through';
 replacement:='(v_invoice_date<c.cutover and not (v_batch is not null and bb_inventory_v2.historical_batch_day(v_invoice_date))) or v_invoice_date<=c.locked_through';
 if strpos(d,old)=0 then raise exception 'Invoice date guard changed';end if;execute replace(d,old,replacement);
 d:=pg_get_functiondef('bb_inventory_v2.cogs_report_json(date,date,text)'::regprocedure);
 old:='if not bb_inventory_v2.is_v2_period(p_start,p_end) then';
 replacement:='if not (bb_inventory_v2.is_v2_period(p_start,p_end) or bb_inventory_v2.historical_report_period(p_start,p_end)) then';
 if strpos(d,old)=0 then raise exception 'COGS route guard changed';end if;d:=replace(d,old,replacement);
 old:='select * from bb_inventory_v2.report_cogs(p_start,p_end,''day'')';
 replacement:='select * from bb_inventory_v2.historical_cogs_combined(p_start,p_end,p_period) where bb_inventory_v2.historical_report_period(p_start,p_end)
 union all select * from bb_inventory_v2.report_cogs(p_start,p_end,''day'') where not bb_inventory_v2.historical_report_period(p_start,p_end)';
 -- SQL may evaluate a set-returning function before its WHERE clause; use
 -- a guarded helper below instead, rather than relying on planner order.
 replacement:='select * from bb_inventory_v2.cogs_daily_for_report(p_start,p_end,p_period)';
 if strpos(d,old)=0 then raise exception 'COGS daily source changed';end if;d:=replace(d,old,replacement);
 old:='''costMethod'',''v2_moving_average''';
 replacement:='''costMethod'',case when bb_inventory_v2.historical_report_period(p_start,p_end) then ''legacy_preserved_plus_v2_late_sales'' else ''v2_moving_average'' end';
 if strpos(d,old)=0 then raise exception 'COGS method label changed';end if;d:=replace(d,old,replacement);
 old:='''valuationRule'',''SUM_OF_SIGNED_POSTED_SALE_COSTS''';
 replacement:='''valuationRule'',case when bb_inventory_v2.historical_report_period(p_start,p_end) then ''FROZEN_LEGACY_PLUS_SIGNED_POSTED_SALE_COSTS'' else ''SUM_OF_SIGNED_POSTED_SALE_COSTS'' end';
 if strpos(d,old)=0 then raise exception 'COGS valuation label changed';end if;d:=replace(d,old,replacement);
 old:='''dataQuality'',jsonb_build_object(''hasIssues'',false)';
 replacement:='''dataQuality'',jsonb_build_object(''hasIssues'',bb_inventory_v2.historical_report_period(p_start,p_end),''historicalBaseline'',bb_inventory_v2.historical_report_period(p_start,p_end),''legacyDiagnosticDetailsNotIncluded'',bb_inventory_v2.historical_report_period(p_start,p_end))';
 if strpos(d,old)=0 then raise exception 'COGS quality label changed';end if;execute replace(d,old,replacement);
 d:=pg_get_functiondef('public.bb_cogs_daily_report(date)'::regprocedure);
 old:='if bb_inventory_v2.is_v2_period(p_date,p_date+1) then';
 replacement:='if bb_inventory_v2.is_v2_period(p_date,p_date+1) or bb_inventory_v2.historical_report_period(p_date,p_date+1) then';
 if strpos(d,old)=0 then raise exception 'Daily report route changed';end if;execute replace(d,old,replacement);
 d:=pg_get_functiondef('public.bb_cogs_monthly_report(integer,integer)'::regprocedure);
 old:='if bb_inventory_v2.is_v2_period(v_start_date,v_end_date) then';
 replacement:='if bb_inventory_v2.is_v2_period(v_start_date,v_end_date) or bb_inventory_v2.historical_report_period(v_start_date,v_end_date) then';
 if strpos(d,old)=0 then raise exception 'Monthly report route changed';end if;execute replace(d,old,replacement);
end $patch$;
create function bb_inventory_v2.cogs_daily_for_report(p_start date,p_end date,p_period text)
returns table(period_start date,location_code text,product_code text,gross_sold_qty numeric,return_qty numeric,net_qty numeric,cogs_usd numeric,sale_average_cost numeric,cost_method text)
language plpgsql stable security invoker set search_path='' as $$
begin
 if bb_inventory_v2.historical_report_period(p_start,p_end) then
  return query select * from bb_inventory_v2.historical_cogs_combined(p_start,p_end,p_period);
 else
  return query select * from bb_inventory_v2.report_cogs(p_start,p_end,'day');
 end if;
end $$;
-- Exact adjustment to any earlier opening. Do not claim a reconciled
-- pre-cutover baseline when the old warehouse/batch history is inconsistent.
create function bb_inventory_v2.historical_opening_adjustment(p_month date)
returns table(product_code text,warehouse_delta numeric,batch_delta numeric,damage_delta numeric,good_value_delta_usd numeric,damage_value_delta_usd numeric)
language plpgsql stable security invoker set search_path='' as $$
begin
 if p_month is null or not isfinite(p_month) or extract(day from p_month)<>1 then raise exception 'Month boundary required';end if;
 if not exists(select from bb_inventory_v2.control c join bb_inventory_v2.historical_batch_policy b on b.snapshot_ref=c.snapshot_ref where c.singleton and c.enabled) then raise exception 'Historical batch policy not active';end if;
 return query with d as (
  select e.product_code,e.source_scope s,e.source_pool p,-e.qty q,-e.value_usd v from bb_inventory_v2.event e cross join bb_inventory_v2.control c where c.singleton and e.business_date<c.cutover and e.business_date<p_month and e.source_scope is not null
  union all
  select e.product_code,e.target_scope,e.target_pool,e.qty,e.value_usd from bb_inventory_v2.event e cross join bb_inventory_v2.control c where c.singleton and e.business_date<c.cutover and e.business_date<p_month and e.target_scope is not null
 )
 select d.product_code,coalesce(sum(q) filter(where s like 'W:%'),0),coalesce(sum(q) filter(where s like 'B:%'),0),coalesce(sum(q) filter(where s like 'D:%'),0),coalesce(sum(v) filter(where p='GOOD'),0),coalesce(sum(v) filter(where p like 'D:%'),0) from d group by d.product_code;
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
