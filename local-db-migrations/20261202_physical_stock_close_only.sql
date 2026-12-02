begin;
create or replace function public.bb_psc_open_v2(p_id uuid,p_location text,p_date date,p_opening jsonb) returns uuid language plpgsql security definer set search_path='' as $$
begin
 if p_id is null or p_location is null or p_date is null or not public.bb_psc_allowed_v1('create',p_location) then raise exception 'Access denied';end if;
 if p_date>(now() at time zone 'Asia/Phnom_Penh')::date or not exists(select 1 from public.locations where location_code=p_location and active) then raise exception 'Invalid location or date';end if;
 if jsonb_typeof(p_opening) is distinct from 'object' then raise exception 'Invalid opening stock';end if;
 if exists(select 1 from jsonb_each(p_opening) e where jsonb_typeof(e.value) is distinct from 'number' or (e.value::text)::numeric<0 or (e.value::text)::numeric>1000000000 or not exists(select 1 from public.products p where p.product_code=e.key and p.track_stock and p.active)) then raise exception 'Invalid opening product or quantity';end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 if exists(select 1 from public.physical_stock_reports_v2 where id=p_id and location_code=p_location and opened_by=auth.uid() and opened_date=p_date and opening=p_opening) then return p_id;end if;
 if exists(select 1 from public.physical_stock_reports_v2 where location_code=p_location and closed_at is null) then raise exception 'Opening already exists. Refresh the warehouse.';end if;
 if exists(select 1 from public.physical_stock_reports_v2 where location_code=p_location and closed_date>p_date) then raise exception 'Opening date cannot precede the previous report closing date';end if;
 insert into public.physical_stock_reports_v2(id,location_code,opened_date,opened_by,opening) values(p_id,p_location,p_date,auth.uid(),p_opening);
 return p_id;
end $$;

create function public.bb_psc_close_only_v2(p_report uuid,p_location text,p_version text) returns uuid language plpgsql security definer set search_path='' as $$
declare d date:=(now() at time zone 'Asia/Phnom_Penh')::date; q jsonb;
begin
 if p_report is null or p_location is null or not public.bb_psc_allowed_v1('approve',p_location) then raise exception 'Close report permission required';end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 if exists(select 1 from public.physical_stock_reports_v2 where prior_report_id=p_report and location_code=p_location) then raise exception 'Report already closed with carry forward';end if;
 if exists(select 1 from public.physical_stock_reports_v2 where id=p_report and location_code=p_location and closed_at is not null) then return p_report;end if;
 perform public.bb_psc_require_active_v2(p_report,p_location,d);
 if p_version is distinct from public.bb_psc_version_v2(p_report,d) then raise exception 'Stock changed. Refresh the closing preview.';end if;
 select coalesce(jsonb_object_agg(s.product_code,s.closing) filter(where s.closing<>0),'{}'::jsonb) into q from public.bb_psc_summary_v2(p_report,d) s;
 update public.physical_stock_reports_v2 set closed_date=d,closed_at=clock_timestamp(),closed_by=auth.uid(),closing=q where id=p_report and location_code=p_location;
 return p_report;
end $$;
revoke all on function public.bb_psc_close_only_v2(uuid,text,text) from public,anon,authenticated;
grant execute on function public.bb_psc_close_only_v2(uuid,text,text) to authenticated;
commit;
