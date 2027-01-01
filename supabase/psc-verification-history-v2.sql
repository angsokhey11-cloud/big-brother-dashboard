create schema if not exists bb_psc_reporting_private;
revoke all on schema bb_psc_reporting_private from public,anon;
grant usage on schema bb_psc_reporting_private to authenticated;
-- Reporting only: reuses the existing warehouse/module permission boundary.
create or replace function bb_psc_reporting_private.verification_history_v2(
 p_location text,p_from date,p_to date,p_report uuid default null,p_offset integer default 0,p_limit integer default 30
) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare total bigint; records jsonb;
begin
 if auth.uid() is null or p_location is null or not public.bb_psc_allowed_v1('view',p_location) then
  raise exception 'Access denied' using errcode='42501';
 end if;
 if p_from is null or p_to is null or p_from>p_to or p_to>(now() at time zone 'Asia/Phnom_Penh')::date
    or p_offset is null or p_offset<0 or p_limit is null or p_limit<1 or p_limit>100 then
  raise exception 'Invalid verification history filters';
 end if;
 if p_report is not null and not exists(select 1 from public.physical_stock_reports_v2 r where r.id=p_report and r.location_code=p_location and r.deleted_at is null) then
  raise exception 'Report unavailable' using errcode='42501';
 end if;
 select count(*) into total
 from public.physical_stock_counts_v1 c join public.physical_stock_reports_v2 r on r.id=c.report_id and r.location_code=c.location_code
 where c.location_code=p_location and r.deleted_at is null and c.working_date between p_from and p_to
   and (p_report is null or c.report_id=p_report);
 select coalesce(jsonb_agg(to_jsonb(x) order by x.working_date desc,x.created_at desc,x.id desc),'[]'::jsonb) into records
 from (
  select c.id,c.report_id,r.report_no,c.working_date,c.created_at,c.created_by,
    u.staff_id, s.staff_name,c.expected,c.counted,c.explanation,
    c.ledger_version=public.bb_psc_version_v2(r.id,c.working_date) as is_current
  from public.physical_stock_counts_v1 c
  join public.physical_stock_reports_v2 r on r.id=c.report_id and r.location_code=c.location_code
  left join public.app_users u on u.user_id=c.created_by
  left join public.staff s on s.staff_id=u.staff_id
  where c.location_code=p_location and r.deleted_at is null and c.working_date between p_from and p_to
    and (p_report is null or c.report_id=p_report)
  order by c.working_date desc,c.created_at desc,c.id desc
  offset p_offset limit p_limit
 ) x;
 return jsonb_build_object('total',total,'records',records);
end;
$$;
revoke all on function bb_psc_reporting_private.verification_history_v2(text,date,date,uuid,integer,integer) from public,anon;
grant execute on function bb_psc_reporting_private.verification_history_v2(text,date,date,uuid,integer,integer) to authenticated;

create or replace function public.bb_psc_verification_history_v2(
 p_location text,p_from date,p_to date,p_report uuid default null,p_offset integer default 0,p_limit integer default 30
) returns jsonb
language sql stable security invoker set search_path = ''
as $$
 select bb_psc_reporting_private.verification_history_v2(p_location,p_from,p_to,p_report,p_offset,p_limit);
$$;
revoke all on function public.bb_psc_verification_history_v2(text,date,date,uuid,integer,integer) from public,anon;
grant execute on function public.bb_psc_verification_history_v2(text,date,date,uuid,integer,integer) to authenticated;
