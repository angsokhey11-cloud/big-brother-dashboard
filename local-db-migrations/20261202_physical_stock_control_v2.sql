-- Physical stock V2: one active report per warehouse. Isolated from accounting.
begin;
lock table public.physical_stock_movements_v1,public.physical_stock_counts_v1 in access exclusive mode;
create table public.physical_stock_reports_v2(
 id uuid primary key default gen_random_uuid(),
 location_code text not null references public.locations(location_code),
 report_no bigint generated always as identity unique,
 opened_date date not null,
 opened_at timestamptz not null default clock_timestamp(),
 opened_by uuid,
 opening jsonb not null default '{}' check(jsonb_typeof(opening)='object'),
 prior_report_id uuid unique references public.physical_stock_reports_v2(id),
 closed_date date,closed_at timestamptz,closed_by uuid,closing jsonb,
 check((closed_at is null and closed_date is null and closing is null) or (closed_at is not null and closed_date is not null and closed_date>=opened_date and jsonb_typeof(closing)='object'))
);
create unique index physical_stock_one_active_v2 on public.physical_stock_reports_v2(location_code) where closed_at is null;
alter table public.physical_stock_reports_v2 enable row level security;
revoke all on public.physical_stock_reports_v2 from public,anon,authenticated;
alter table public.physical_stock_movements_v1 add column report_id uuid references public.physical_stock_reports_v2(id);
alter table public.physical_stock_counts_v1 add column report_id uuid references public.physical_stock_reports_v2(id);
-- Preserve V1 as its first active report with zero opening, not reclassify any transactions.
insert into public.physical_stock_reports_v2(location_code,opened_date)
select location_code,min(working_date) from (select location_code,working_date from public.physical_stock_movements_v1 union all select location_code,working_date from public.physical_stock_counts_v1) a group by location_code;
update public.physical_stock_movements_v1 m set report_id=r.id from public.physical_stock_reports_v2 r where r.location_code=m.location_code;
update public.physical_stock_counts_v1 c set report_id=r.id from public.physical_stock_reports_v2 r where r.location_code=c.location_code;
alter table public.physical_stock_movements_v1 alter column report_id set not null;
alter table public.physical_stock_counts_v1 alter column report_id set not null;
create index physical_stock_movements_report_v2 on public.physical_stock_movements_v1(report_id,working_date);
create index physical_stock_counts_report_v2 on public.physical_stock_counts_v1(report_id,working_date);
update public.app_module_catalog set allow_approve=true where module_key='route.physical-stock-control';

create function public.bb_psc_require_active_v2(p_report uuid,p_location text,p_date date) returns void language plpgsql security invoker set search_path='' as $$
begin
 if not exists(select 1 from public.physical_stock_reports_v2 r where r.id=p_report and r.location_code=p_location and r.closed_at is null and (p_date is null or p_date>=r.opened_date)) then raise exception 'Report closed or date outside active report. Refresh and select the active report.';end if;
end $$;
create function public.bb_psc_version_v2(p_report uuid,p_date date) returns text language sql stable security invoker set search_path='' as $$
 select md5(p_report::text||':'||coalesce(string_agg(id::text||':'||coalesce(extract(epoch from voided_at)::text,''),',' order by id),'')) from public.physical_stock_movements_v1 where report_id=p_report and working_date<=p_date
$$;
create function public.bb_psc_summary_v2(p_report uuid,p_date date)
returns table(product_code text,opening numeric,stock_in numeric,stock_out numeric,additional numeric,closing numeric)
language sql stable security invoker set search_path='' as $$
 with o as (select e.key code,(e.value::text)::numeric qty from public.physical_stock_reports_v2 r cross join lateral jsonb_each(r.opening) e where r.id=p_report),
 m as (select l->>'product_code' code,
 coalesce(sum((l->>'qty')::numeric) filter(where t.movement_type='in'),0) ins,
 coalesce(sum((l->>'qty')::numeric) filter(where t.movement_type='out'),0) outs,
 coalesce(sum((l->>'qty')::numeric) filter(where t.movement_type='add'),0) adds
 from public.physical_stock_movements_v1 t cross join lateral jsonb_array_elements(t.lines) l where t.report_id=p_report and t.working_date<=p_date and t.voided_at is null group by 1)
 select coalesce(o.code,m.code),coalesce(o.qty,0),coalesce(m.ins,0),coalesce(m.outs,0),coalesce(m.adds,0),coalesce(o.qty,0)+coalesce(m.ins,0)-coalesce(m.outs,0)+coalesce(m.adds,0) from o full join m on m.code=o.code
$$;
-- Preserve validity of V1 verification when it still matched the V1 ledger.
update public.physical_stock_counts_v1 c set ledger_version=public.bb_psc_version_v2(c.report_id,c.working_date) where c.ledger_version=public.bb_psc_version_v1(c.location_code,c.working_date);
create function public.bb_psc_bootstrap_v2() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not public.bb_psc_allowed_v1('view') then raise exception 'Access denied'; end if;
 return jsonb_build_object(
 'locations',coalesce((select jsonb_agg(jsonb_build_object('code',location_code,'name',location_name) order by location_name) from public.locations where active and public.bb_psc_allowed_v1('view',location_code)),'[]'::jsonb),
 'products',coalesce((select jsonb_agg(jsonb_build_object('code',product_code,'name',product_name,'unit',unit,'active',active) order by product_name) from public.products where track_stock),'[]'::jsonb),
 'canClose',public.bb_psc_allowed_v1('approve'),'canCreate',public.bb_psc_allowed_v1('create'),'canEdit',public.bb_psc_allowed_v1('edit'),
 'today',(now() at time zone 'Asia/Phnom_Penh')::date);
end $$;

create function public.bb_psc_reports_v2(p_location text) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if p_location is null or not public.bb_psc_allowed_v1('view',p_location) then raise exception 'Access denied';end if;
 return coalesce((select jsonb_agg(to_jsonb(r) order by report_no desc) from public.physical_stock_reports_v2 r where location_code=p_location),'[]'::jsonb);
end $$;
create function public.bb_psc_report_v2(p_location text,p_report uuid,p_date date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r public.physical_stock_reports_v2%rowtype; d date;
begin
 if p_location is null or p_report is null or p_date is null or not public.bb_psc_allowed_v1('view',p_location) then raise exception 'Access denied';end if;
 select * into r from public.physical_stock_reports_v2 where id=p_report and location_code=p_location;
 if not found then raise exception 'Report unavailable';end if;
 d:=coalesce(r.closed_date,(now() at time zone 'Asia/Phnom_Penh')::date);
 return jsonb_build_object('report',to_jsonb(r),'version',public.bb_psc_version_v2(r.id,d),
 'summary',coalesce((select jsonb_agg(to_jsonb(s) order by s.product_code) from public.bb_psc_summary_v2(r.id,d) s),'[]'::jsonb),
 'records',coalesce((select jsonb_agg(to_jsonb(m) order by working_date,created_at,id) from public.physical_stock_movements_v1 m where m.report_id=r.id),'[]'::jsonb),
 'counts',coalesce((select jsonb_agg(to_jsonb(c)||jsonb_build_object('is_current',c.ledger_version=public.bb_psc_version_v2(r.id,c.working_date)) order by working_date desc,created_at desc) from public.physical_stock_counts_v1 c where c.report_id=r.id),'[]'::jsonb),
 'daily',jsonb_build_object('date',p_date,'version',public.bb_psc_version_v2(r.id,p_date),'summary',coalesce((select jsonb_agg(to_jsonb(s) order by s.product_code) from public.bb_psc_summary_v2(r.id,p_date) s),'[]'::jsonb)));
end $$;
create function public.bb_psc_open_v2(p_id uuid,p_location text,p_date date,p_opening jsonb) returns uuid language plpgsql security definer set search_path='' as $$
begin
 if p_id is null or p_location is null or p_date is null or not public.bb_psc_allowed_v1('create',p_location) then raise exception 'Access denied';end if;
 if p_date>(now() at time zone 'Asia/Phnom_Penh')::date or not exists(select 1 from public.locations where location_code=p_location and active) then raise exception 'Invalid location or date';end if;
 if jsonb_typeof(p_opening) is distinct from 'object' then raise exception 'Invalid opening stock';end if;
 if exists(select 1 from jsonb_each(p_opening) e where jsonb_typeof(e.value) is distinct from 'number' or (e.value::text)::numeric<0 or (e.value::text)::numeric>1000000000 or not exists(select 1 from public.products p where p.product_code=e.key and p.track_stock and p.active)) then raise exception 'Invalid opening product or quantity';end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 if exists(select 1 from public.physical_stock_reports_v2 where id=p_id and location_code=p_location and opened_by=auth.uid() and opened_date=p_date and opening=p_opening) then return p_id;end if;
 if exists(select 1 from public.physical_stock_reports_v2 where location_code=p_location) then raise exception 'Opening already exists. Refresh the warehouse.';end if;
 insert into public.physical_stock_reports_v2(id,location_code,opened_date,opened_by,opening) values(p_id,p_location,p_date,auth.uid(),p_opening);
 return p_id;
end $$;
create function public.bb_psc_close_v2(p_report uuid,p_location text,p_version text) returns uuid language plpgsql security definer set search_path='' as $$
declare d date:=(now() at time zone 'Asia/Phnom_Penh')::date; q jsonb; next_id uuid;
begin
 if p_report is null or p_location is null or not public.bb_psc_allowed_v1('approve',p_location) then raise exception 'Close report permission required';end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 select id into next_id from public.physical_stock_reports_v2 where prior_report_id=p_report and location_code=p_location;
 if next_id is not null then return next_id;end if;
 perform public.bb_psc_require_active_v2(p_report,p_location,d);
 if p_version is distinct from public.bb_psc_version_v2(p_report,d) then raise exception 'Stock changed. Refresh the closing preview.';end if;
 select coalesce(jsonb_object_agg(s.product_code,s.closing) filter(where s.closing<>0),'{}'::jsonb) into q from public.bb_psc_summary_v2(p_report,d) s;
 update public.physical_stock_reports_v2 set closed_date=d,closed_at=clock_timestamp(),closed_by=auth.uid(),closing=q where id=p_report;
 insert into public.physical_stock_reports_v2(location_code,opened_date,opened_by,opening,prior_report_id) values(p_location,d,auth.uid(),q,p_report) returning id into next_id;
 return next_id;
end $$;
create function public.bb_psc_save_v2(p_report uuid,p_id uuid,p_location text,p_date date,p_type text,p_reference text,p_lines jsonb,p_replace uuid default null,p_reason text default null) returns uuid
language plpgsql security definer set search_path='' as $$
declare n int; old_row public.physical_stock_movements_v1%rowtype;
begin
 if p_location is null or p_date is null or p_id is null or not public.bb_psc_allowed_v1(case when p_replace is null then 'create' else 'edit' end,p_location) then raise exception 'Access denied'; end if;
 if p_type is null or p_date>(now() at time zone 'Asia/Phnom_Penh')::date or p_type not in ('in','out','add') or nullif(btrim(p_reference),'') is null or length(p_reference)>2000 then raise exception 'Invalid date, type or reference'; end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 perform public.bb_psc_require_active_v2(p_report,p_location,p_date);
 if exists(select 1 from public.physical_stock_movements_v1 where id=p_id and report_id=p_report and created_by=auth.uid() and location_code=p_location and working_date=p_date and movement_type=p_type and reference=btrim(p_reference) and lines=p_lines and replaces_id is not distinct from p_replace) then return p_id; end if;
 if jsonb_typeof(p_lines) is distinct from 'array' or jsonb_array_length(p_lines) not between 1 and 500 then raise exception 'Select products'; end if;
 select count(distinct l->>'product_code') into n from jsonb_array_elements(p_lines) l;
 if n<>jsonb_array_length(p_lines) or exists(select 1 from jsonb_array_elements(p_lines) l where jsonb_typeof(l->'qty') is distinct from 'number' or (l->>'qty')::numeric<=0 or (l->>'qty')::numeric>1000000000 or not exists(select 1 from public.products p where p.product_code=l->>'product_code' and p.track_stock and (p.active or p_replace is not null))) then raise exception 'Invalid or duplicate product/quantity'; end if;
 if p_replace is not null then
  select * into old_row from public.physical_stock_movements_v1 where id=p_replace and report_id=p_report and location_code=p_location and working_date=p_date and voided_at is null for update;
  if not found or nullif(btrim(p_reason),'') is null then raise exception 'Correction requires original transaction and reason'; end if;
  update public.physical_stock_movements_v1 set voided_at=clock_timestamp(),voided_by=auth.uid(),void_reason=btrim(p_reason) where id=p_replace;
 end if;
 insert into public.physical_stock_movements_v1(id,location_code,working_date,movement_type,reference,lines,created_by,replaces_id,report_id) values(p_id,p_location,p_date,p_type,btrim(p_reference),p_lines,auth.uid(),p_replace,p_report);
 return p_id;
end $$;
create function public.bb_psc_void_v2(p_report uuid,p_id uuid,p_location text,p_reason text) returns void language plpgsql security definer set search_path='' as $$
begin
 if p_location is null or not public.bb_psc_allowed_v1('edit',p_location) then raise exception 'Access denied'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception 'Reason required'; end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 perform public.bb_psc_require_active_v2(p_report,p_location,null);
 update public.physical_stock_movements_v1 set voided_at=clock_timestamp(),voided_by=auth.uid(),void_reason=btrim(p_reason) where id=p_id and report_id=p_report and location_code=p_location and voided_at is null;
 if not found then raise exception 'Transaction unavailable'; end if;
end $$;
create function public.bb_psc_count_v2(p_report uuid,p_id uuid,p_location text,p_date date,p_version text,p_counts jsonb,p_note text) returns uuid language plpgsql security definer set search_path='' as $$
declare expected jsonb; different boolean;
begin
 if p_location is null or p_date is null or p_id is null or not public.bb_psc_allowed_v1('create',p_location) then raise exception 'Access denied'; end if;
 if p_date>(now() at time zone 'Asia/Phnom_Penh')::date then raise exception 'Invalid date'; end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 perform public.bb_psc_require_active_v2(p_report,p_location,p_date);
 if exists(select 1 from public.physical_stock_counts_v1 where id=p_id and report_id=p_report and location_code=p_location and working_date=p_date and created_by=auth.uid() and ledger_version=p_version and counted=p_counts and explanation=coalesce(btrim(p_note),'')) then return p_id; end if;
 if p_version is distinct from public.bb_psc_version_v2(p_report,p_date) then raise exception 'Stock changed. Reload and verify again.'; end if;
 if jsonb_typeof(p_counts) is distinct from 'object' then raise exception 'Invalid count'; end if;
 select coalesce(jsonb_object_agg(s.product_code,s.closing),'{}'::jsonb) into expected from public.bb_psc_summary_v2(p_report,p_date) s;
 if exists(select 1 from jsonb_object_keys(expected) k where not p_counts ? k) or exists(select 1 from jsonb_each(p_counts) e where jsonb_typeof(e.value)<>'number' or (e.value::text)::numeric<0 or (e.value::text)::numeric>1000000000 or not exists(select 1 from public.products p where p.product_code=e.key and p.track_stock)) then raise exception 'Count every listed product, including zero'; end if;
 select exists(select 1 from jsonb_each(p_counts) e where (e.value::text)::numeric<>coalesce((expected->>e.key)::numeric,0)) into different;
 if different and nullif(btrim(p_note),'') is null then raise exception 'Explain differences'; end if;
 insert into public.physical_stock_counts_v1(id,location_code,working_date,ledger_version,counted,expected,explanation,created_by,report_id) values(p_id,p_location,p_date,p_version,p_counts,expected,coalesce(btrim(p_note),''),auth.uid(),p_report);
 return p_id;
end $$;
-- Prevent stale V1 clients from bypassing closed report boundaries.
revoke execute on function public.bb_psc_bootstrap_v1(),public.bb_psc_day_v1(text,date),public.bb_psc_save_v1(uuid,text,date,text,text,jsonb,uuid,text),public.bb_psc_void_v1(uuid,text,text),public.bb_psc_count_v1(uuid,text,date,text,jsonb,text) from public,anon,authenticated;
revoke all on function public.bb_psc_require_active_v2(uuid,text,date),public.bb_psc_version_v2(uuid,date),public.bb_psc_summary_v2(uuid,date) from public,anon,authenticated;
revoke all on function public.bb_psc_bootstrap_v2(),public.bb_psc_reports_v2(text),public.bb_psc_report_v2(text,uuid,date),public.bb_psc_open_v2(uuid,text,date,jsonb),public.bb_psc_close_v2(uuid,text,text),public.bb_psc_save_v2(uuid,uuid,text,date,text,text,jsonb,uuid,text),public.bb_psc_void_v2(uuid,uuid,text,text),public.bb_psc_count_v2(uuid,uuid,text,date,text,jsonb,text) from public,anon,authenticated;
grant execute on function public.bb_psc_bootstrap_v2(),public.bb_psc_reports_v2(text),public.bb_psc_report_v2(text,uuid,date),public.bb_psc_open_v2(uuid,text,date,jsonb),public.bb_psc_close_v2(uuid,text,text),public.bb_psc_save_v2(uuid,uuid,text,date,text,text,jsonb,uuid,text),public.bb_psc_void_v2(uuid,uuid,text,text),public.bb_psc_count_v2(uuid,uuid,text,date,text,jsonb,text) to authenticated;
commit;
