-- Historical cost baseline candidate. Capture while disabled under the same
-- full writer freeze as the approved opening. No old sales are unlocked here.
begin;
create table bb_inventory_v2.historical_cogs_manifest(
 snapshot_ref text primary key references bb_inventory_v2.transition_capture,
 first_month date not null check(extract(day from first_month)=1),
 cutoff date not null check(extract(day from cutoff)=1 and cutoff>first_month),
 fingerprint text not null check(fingerprint ~ '^[0-9a-f]{64}$'),
 captured_at timestamptz not null default clock_timestamp()
);
create table bb_inventory_v2.historical_cogs_row(
 snapshot_ref text not null references bb_inventory_v2.historical_cogs_manifest,
 method text not null check(method in ('daily','monthly','monthly_daily')),
 report_date date not null,location_code text not null,product_code text not null,
 gross_qty numeric not null,return_qty numeric not null,net_qty numeric not null,cogs_usd numeric not null,
 primary key(snapshot_ref,method,report_date,location_code,product_code),
 check(net_qty=gross_qty-return_qty)
);
alter table bb_inventory_v2.historical_cogs_manifest enable row level security;
alter table bb_inventory_v2.historical_cogs_row enable row level security;
revoke all on bb_inventory_v2.historical_cogs_manifest,bb_inventory_v2.historical_cogs_row from public,anon,authenticated;
create trigger historical_cogs_manifest_immutable before update or delete on bb_inventory_v2.historical_cogs_manifest for each row execute function bb_inventory_v2.protect_event();
create trigger historical_cogs_row_immutable before update or delete on bb_inventory_v2.historical_cogs_row for each row execute function bb_inventory_v2.protect_event();

-- The daily and monthly legacy methods deliberately differ. Preserve each
-- independently rather than recomputing old sales at a V2 average.
create function bb_inventory_v2.historical_cogs_preview(p_first date,p_cutoff date)
returns table(method text,report_date date,location_code text,product_code text,gross_qty numeric,return_qty numeric,net_qty numeric,cogs_usd numeric)
language plpgsql stable security invoker set search_path='' as $$
declare m date;
begin
 if p_first is null or p_cutoff is null or not isfinite(p_first) or not isfinite(p_cutoff) or p_first>=p_cutoff
 or extract(day from p_first)<>1 or extract(day from p_cutoff)<>1 then raise exception 'Historical COGS needs whole months';end if;
 if not exists(select from bb_inventory_v2.control where singleton and not enabled and snapshot_ref is null) then raise exception 'Historical baseline requires disabled unseeded register';end if;
 for m in select generate_series(p_first::timestamp,(p_cutoff-1)::timestamp,interval '1 month')::date loop
  return query select 'daily'::text,r.report_date,r.location_code,r.product_code,r.total_sold_qty_gross,r.total_return_qty,r.total_sold_qty,r.cogs_usd
   from public.bb_cogs_period_rows_internal(m,(m+interval '1 month')::date) r;
  return query select 'monthly'::text,m,r.location_code,r.product_code,r.total_sold_qty_gross,r.total_return_qty,r.total_sold_qty,r.cogs_usd
   from public.bb_cogs_monthly_rows_v2_internal(m,(m+interval '1 month')::date) r;
  -- The historical monthly daily breakdown uses the monthly basis, not
  -- standalone daily COGS. Allocate at six decimals and reconcile the
  -- rounding residual against the exact official monthly SKU/location total.
  return query with dd as (
   select r.report_date d,r.location_code loc,r.product_code code,r.total_sold_qty_gross gross,r.total_return_qty ret,r.total_sold_qty net,
    round(r.purchased_sold_qty*coalesce(b.monthly_average_purchased_cost,0),6) cost
   from public.bb_cogs_period_rows_internal(m,(m+interval '1 month')::date) r
   left join public.bb_cogs_monthly_cost_basis_internal(m,(m+interval '1 month')::date) b using(product_code)
  ), mm as (
   select r.location_code loc,r.product_code code,r.cogs_usd cost
   from public.bb_cogs_monthly_rows_v2_internal(m,(m+interval '1 month')::date) r
  ), rr as (
   select dd.*,mm.cost-sum(dd.cost) over(partition by dd.loc,dd.code) residual,
    row_number() over(partition by dd.loc,dd.code order by dd.d desc) rn
   from dd join mm using(loc,code)
  )
  select 'monthly_daily'::text,rr.d,rr.loc,rr.code,rr.gross,rr.ret,rr.net,rr.cost+case when rr.rn=1 then rr.residual else 0 end from rr;

 end loop;
end $$;

create function bb_inventory_v2.capture_historical_cogs(p_snapshot text,p_first date,p_cutoff date,p_expected text)
returns bigint language plpgsql security invoker set search_path='' as $$
declare doc jsonb; fp text; n bigint;
begin
 perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
 lock table bb_inventory_v2.control in access exclusive mode;
 if not exists(select from bb_inventory_v2.transition_capture c where c.snapshot_ref=p_snapshot and c.month_start=p_cutoff)
 or not bb_inventory_v2.transition_matches(p_cutoff,p_snapshot)
 then raise exception 'Historical baseline requires verified transition archive';end if;
 -- Full locks on all writer sources are required by the activation runner;
 -- the candidate is not itself an activation RPC.
 select coalesce(jsonb_agg(to_jsonb(r) order by r.method,r.report_date,r.location_code,r.product_code),'[]') into doc
 from bb_inventory_v2.historical_cogs_preview(p_first,p_cutoff) r;
 fp:=encode(sha256(convert_to(doc::text,'UTF8')),'hex');
 if fp is distinct from p_expected then raise exception 'Historical COGS fingerprint changed';end if;
 insert into bb_inventory_v2.historical_cogs_manifest(snapshot_ref,first_month,cutoff,fingerprint) values(p_snapshot,p_first,p_cutoff,fp);
 insert into bb_inventory_v2.historical_cogs_row
 select p_snapshot,r.* from jsonb_to_recordset(doc) r(method text,report_date date,location_code text,product_code text,gross_qty numeric,return_qty numeric,net_qty numeric,cogs_usd numeric);
 get diagnostics n=row_count;
 if n<>jsonb_array_length(doc) then raise exception 'Historical COGS row count mismatch';end if;
 if exists(
  with daily as(select date_trunc('month',report_date)::date m,location_code,product_code,sum(gross_qty) gross,sum(return_qty) ret,sum(net_qty) net from bb_inventory_v2.historical_cogs_row where snapshot_ref=p_snapshot and method='daily' group by 1,2,3),
  monthly as(select report_date m,location_code,product_code,gross_qty gross,return_qty ret,net_qty net from bb_inventory_v2.historical_cogs_row where snapshot_ref=p_snapshot and method='monthly')
  select from daily d full join monthly m using(m,location_code,product_code) where d.gross is distinct from m.gross or d.ret is distinct from m.ret or d.net is distinct from m.net
 ) then raise exception 'Historical daily/monthly quantity baseline disagrees';end if;
 if exists(
  with d as(select date_trunc('month',report_date)::date m,location_code,product_code,sum(cogs_usd) cost from bb_inventory_v2.historical_cogs_row where snapshot_ref=p_snapshot and method='monthly_daily' group by 1,2,3),
  m as(select report_date m,location_code,product_code,cogs_usd cost from bb_inventory_v2.historical_cogs_row where snapshot_ref=p_snapshot and method='monthly')
  select from d full join m using(m,location_code,product_code) where d.cost is distinct from m.cost
 ) then raise exception 'Historical monthly daily cost baseline disagrees';end if;
 return n;
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
