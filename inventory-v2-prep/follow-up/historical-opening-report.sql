-- Rehearsal read model for historical opening quantities. Do not fabricate
-- missing historical damaged carrying values or hide negative legacy balances.
begin;
create table bb_inventory_v2.historical_opening_manifest(
 snapshot_ref text primary key references bb_inventory_v2.historical_cogs_manifest,
 fingerprint text not null check(fingerprint ~ '^[0-9a-f]{64}$'),
 captured_at timestamptz not null default clock_timestamp()
);
create table bb_inventory_v2.historical_opening_row(
 snapshot_ref text not null references bb_inventory_v2.historical_opening_manifest,
 month_start date not null, product_code text not null,
 warehouse_qty numeric not null,batch_qty numeric not null,damage_qty numeric not null,
 legacy_good_value_usd numeric,
 primary key(snapshot_ref,month_start,product_code)
);
alter table bb_inventory_v2.historical_opening_manifest enable row level security;
alter table bb_inventory_v2.historical_opening_row enable row level security;
revoke all on bb_inventory_v2.historical_opening_manifest,bb_inventory_v2.historical_opening_row from public,anon,authenticated;
create trigger historical_opening_manifest_immutable before update or delete on bb_inventory_v2.historical_opening_manifest for each row execute function bb_inventory_v2.protect_event();
create trigger historical_opening_row_immutable before update or delete on bb_inventory_v2.historical_opening_row for each row execute function bb_inventory_v2.protect_event();

create function bb_inventory_v2.historical_opening_preview(p_first date,p_cutoff date)
returns table(month_start date,product_code text,warehouse_qty numeric,batch_qty numeric,damage_qty numeric,legacy_good_value_usd numeric)
language plpgsql stable security invoker set search_path='' as $$
begin
 if p_first is null or p_cutoff is null or p_first>=p_cutoff or not isfinite(p_first) or not isfinite(p_cutoff) or extract(day from p_first)<>1 or extract(day from p_cutoff)<>1
 or not exists(select from bb_inventory_v2.control where singleton and not enabled and snapshot_ref is null) then raise exception 'Historical opening preview requires disabled unseeded month range';end if;
 return query
 with months as (select generate_series(p_first::timestamp,(p_cutoff-1)::timestamp,interval '1 month')::date m),
 reg as (select r.product_code code,r.warehouse_good+r.warehouse_zero_cost wh,r.damaged dmg from public.bb_stock_product_rows_zero_cost_v1_internal() r),
 batches as (select i.product_code code,sum(i.pending_qty_snapshot) batch from public.stock_batch_items i join public.stock_batches b using(batch_id) where upper(b.status)='OPEN' group by 1),
 held as(select h.product_code code,sum(h.reported_qty-h.received_qty) held from public.bb_batch_damage_reports h where h.reported_qty>h.received_qty group by 1),
 x as (select a.product_code code,a.activity_date,a.from_bucket bucket,a.qty from public.stock_activity a union all select a.product_code,a.activity_date,a.to_bucket,-a.qty from public.stock_activity a),
 d as(select m.m,x.code,coalesce(sum(qty) filter(where bucket in('WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST')),0) wh,coalesce(sum(qty) filter(where bucket in('BATCH_PENDING','BATCH_ZERO_COST')),0) batch,coalesce(sum(qty) filter(where bucket in('DAMAGED','BATCH_DAMAGE_HELD')),0) dmg from months m join x on activity_date>=m.m group by 1,2),
 basis as(select m.m,b.product_code code,b.opening_purchased_value_usd val from months m cross join lateral public.bb_cogs_monthly_cost_basis_internal(m.m,(m.m+interval '1 month')::date) b),
 sku as(select code from reg union select code from batches union select code from held union select code from d union select code from basis),
 v as(select m.m,k.code,coalesce(r.wh,0)+coalesce(d.wh,0) wh,coalesce(b.batch,0)+coalesce(d.batch,0) batch,coalesce(r.dmg,0)+coalesce(h.held,0)+coalesce(d.dmg,0) dmg,bs.val
 from months m cross join sku k left join reg r using(code) left join batches b using(code) left join held h using(code) left join d using(m,code) left join basis bs using(m,code))
 select v.m,v.code,v.wh,v.batch,v.dmg,v.val from v
 where v.wh<>0 or v.batch<>0 or v.dmg<>0 or coalesce(v.val,0)<>0;
end $$;

create function bb_inventory_v2.capture_historical_opening(p_snapshot text,p_first date,p_cutoff date,p_expected text)
returns bigint language plpgsql security invoker set search_path='' as $$
declare doc jsonb;fp text;n bigint;
begin
 perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
 lock table bb_inventory_v2.control in access exclusive mode;
 if not exists(select from bb_inventory_v2.historical_cogs_manifest h where h.snapshot_ref=p_snapshot and h.first_month=p_first and h.cutoff=p_cutoff)
 or not bb_inventory_v2.transition_matches(p_cutoff,p_snapshot) then raise exception 'Historical opening requires reviewed historical COGS and transition archive';end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.month_start,x.product_code),'[]') into doc from bb_inventory_v2.historical_opening_preview(p_first,p_cutoff) x;
 fp:=encode(sha256(convert_to(doc::text,'UTF8')),'hex');
 if fp is distinct from p_expected then raise exception 'Historical opening fingerprint changed';end if;
 insert into bb_inventory_v2.historical_opening_manifest(snapshot_ref,fingerprint) values(p_snapshot,fp);
 insert into bb_inventory_v2.historical_opening_row select p_snapshot,r.* from jsonb_to_recordset(doc) r(month_start date,product_code text,warehouse_qty numeric,batch_qty numeric,damage_qty numeric,legacy_good_value_usd numeric);
 get diagnostics n=row_count;
 if n<>jsonb_array_length(doc) then raise exception 'Historical opening archive mismatch';end if;
 return n;
end $$;

create function bb_inventory_v2.month_opening_read_model(p_month date)
returns table(product_code text,warehouse_qty numeric,batch_qty numeric,damage_qty numeric,good_value_usd numeric,damage_value_usd numeric,total_value_usd numeric,basis_status text,has_quantity_issue boolean)
language plpgsql stable security invoker set search_path='' as $$
declare cfg bb_inventory_v2.control%rowtype;
begin
 if p_month is null or not isfinite(p_month) or extract(day from p_month)<>1 then raise exception 'Month boundary required';end if;
 select * into strict cfg from bb_inventory_v2.control where singleton;
 if not cfg.enabled then raise exception 'Inventory V2 is not activated';end if;
 if p_month>=cfg.cutover then
  return query select m.product_code,m.warehouse_qty,m.batch_qty,m.damage_qty,m.good_value_usd,m.damage_value_usd,m.total_value_usd,
   case when exists(select from bb_inventory_v2.transition_capture c where c.snapshot_ref=cfg.snapshot_ref) and p_month=cfg.cutover then 'TRANSITION_RECORDED_BOOK_VALUE' else 'V2_POSTED_VALUE' end::text,
   least(m.warehouse_qty,m.batch_qty,m.damage_qty)<0 from bb_inventory_v2.month_beginning_stock(p_month) m;
 else
  if not bb_inventory_v2.historical_report_period(p_month,(p_month+interval '1 month')::date)
  or not exists(select from bb_inventory_v2.historical_opening_manifest h where h.snapshot_ref=cfg.snapshot_ref) then raise exception 'Historical opening not archived';end if;
  return query with b as(select r.* from bb_inventory_v2.historical_opening_row r where r.snapshot_ref=cfg.snapshot_ref and r.month_start=p_month),
  d as(select * from bb_inventory_v2.historical_opening_adjustment(p_month)),
  x as(select coalesce(b.product_code,d.product_code) code,coalesce(b.warehouse_qty,0)+coalesce(d.warehouse_delta,0) wh,
   coalesce(b.batch_qty,0)+coalesce(d.batch_delta,0) batch,coalesce(b.damage_qty,0)+coalesce(d.damage_delta,0) dmg,
   case when b.legacy_good_value_usd is null then null else b.legacy_good_value_usd+coalesce(d.good_value_delta_usd,0) end val
   from b full join d on b.product_code=d.product_code)
  select x.code,x.wh,x.batch,x.dmg,x.val,null::numeric,null::numeric,'LEGACY_RECORDED_PARTIAL_VALUE'::text,
   least(x.wh,x.batch,x.dmg)<0 from x;
 end if;
end $$;

-- New read-only company-wide reporting endpoint. An administrative role AND
-- existing stock-report access are required; never expose the private tables.
create function public.bb_inventory_month_beginning_report(p_month date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or public.bb_is_active_user() is not true or public.bb_is_admin() is not true
 or not (public.bb_has_module_access('Stock Report','view') or public.bb_has_module_access('Stock Management','view'))
 then raise exception 'Beginning stock report access denied';end if;
 return (select jsonb_build_object('monthStart',p_month,'rows',coalesce(jsonb_agg(to_jsonb(r)||jsonb_build_object('product_name',coalesce((select p.product_name from public.products p where p.product_code=r.product_code),r.product_code)) order by r.product_code),'[]'),
 'hasQuantityIssues',coalesce(bool_or(r.has_quantity_issue),false),
 'hasPartialHistoricalValues',coalesce(bool_or(r.basis_status='LEGACY_RECORDED_PARTIAL_VALUE'),false))
 from bb_inventory_v2.month_opening_read_model(p_month) r);
end $$;
revoke all on function public.bb_inventory_month_beginning_report(date) from public,anon,authenticated;
grant execute on function public.bb_inventory_month_beginning_report(date) to authenticated;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_report_fast()'::regprocedure);
old text:='return bb_inventory_v2.live_stock_payload((select revision::text from public.stock_cutover_state where state_id=''MAIN''));';
begin
 if strpos(d,old)=0 then raise exception 'Live stock report capability anchor changed';end if;
 execute replace(d,old,'return bb_inventory_v2.live_stock_payload((select revision::text from public.stock_cutover_state where state_id=''MAIN''))||jsonb_build_object(''canViewBeginningStock'',public.bb_is_admin());');
end $patch$;
commit;
