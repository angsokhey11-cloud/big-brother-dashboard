begin;
CREATE OR REPLACE FUNCTION public.bb_psc_report_v2(p_location text, p_report uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.physical_stock_reports_v2%rowtype; d date;
begin
 if p_location is null or p_report is null or p_date is null or not public.bb_psc_allowed_v1('view',p_location) then raise exception 'Access denied';end if;
 select * into r from public.physical_stock_reports_v2 where id=p_report and location_code=p_location and (deleted_at is null or public.bb_is_admin());
 if not found then raise exception 'Report unavailable';end if;
 d:=coalesce(r.closed_date,(now() at time zone 'Asia/Phnom_Penh')::date);
 return jsonb_build_object('report',to_jsonb(r),'version',public.bb_psc_version_v2(r.id,d),
 'summary',coalesce((select jsonb_agg(to_jsonb(s) order by s.product_code) from public.bb_psc_summary_v2(r.id,d) s),'[]'::jsonb),
 'records',coalesce((select jsonb_agg(to_jsonb(m) order by working_date,created_at,id) from public.physical_stock_movements_v1 m where m.report_id=r.id),'[]'::jsonb),
 'counts',coalesce((select jsonb_agg(to_jsonb(c)||jsonb_build_object('is_current',c.ledger_version=public.bb_psc_version_v2(r.id,c.working_date)) order by working_date desc,created_at desc) from public.physical_stock_counts_v1 c where c.report_id=r.id),'[]'::jsonb),
 'daily',jsonb_build_object('date',p_date,'version',public.bb_psc_version_v2(r.id,p_date),'summary',coalesce((select jsonb_agg(to_jsonb(s) order by s.product_code) from public.bb_psc_summary_v2(r.id,p_date) s),'[]'::jsonb)));
end $function$;
create function public.bb_psc_recycle_v2(p_location text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not public.bb_is_admin() then raise exception 'Admin access required';end if;
 if p_location is null then raise exception 'Warehouse required';end if;
 return coalesce((select jsonb_agg(to_jsonb(r)||jsonb_build_object('can_purge',not exists(select 1 from public.physical_stock_reports_v2 s where s.prior_report_id=r.id)) order by deleted_at desc,report_no desc) from public.physical_stock_reports_v2 r where r.location_code=p_location and r.closed_at is not null and r.deleted_at is not null),'[]'::jsonb);
end $$;
create function public.bb_psc_restore_closed_v2(p_report uuid,p_location text,p_deleted_at timestamptz) returns uuid
language plpgsql security definer set search_path='' as $$
declare r public.physical_stock_reports_v2%rowtype;
begin
 if auth.uid() is null or not public.bb_is_admin() then raise exception 'Admin access required';end if;
 if p_report is null or p_location is null or p_deleted_at is null then raise exception 'Report and deletion timestamp required';end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 select * into r from public.physical_stock_reports_v2 where id=p_report and location_code=p_location for update;
 if not found or r.closed_at is null then raise exception 'Closed report unavailable';end if;
 if r.deleted_at is distinct from p_deleted_at then raise exception 'Report changed. Refresh Recycle Bin.';end if;
 update public.physical_stock_reports_v2 set deleted_at=null,deleted_by=null,delete_reason=null where id=p_report;
 raise log 'BB_PSC_RESTORED report=% admin=%',p_report,auth.uid();
 return p_report;
end $$;
create function public.bb_psc_purge_closed_v2(p_report uuid,p_location text,p_deleted_at timestamptz,p_confirmation text) returns uuid
language plpgsql security definer set search_path='' as $$
declare r public.physical_stock_reports_v2%rowtype;
begin
 if auth.uid() is null or not public.bb_is_admin() then raise exception 'Admin access required';end if;
 if p_report is null or p_location is null or p_deleted_at is null then raise exception 'Report and deletion timestamp required';end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 select * into r from public.physical_stock_reports_v2 where id=p_report and location_code=p_location for update;
 if not found or r.closed_at is null or r.deleted_at is distinct from p_deleted_at then raise exception 'Report changed. Refresh Recycle Bin.';end if;
 if p_confirmation is distinct from ('DELETE '||r.report_no::text) then raise exception 'Confirmation does not match report number';end if;
 if exists(select 1 from public.physical_stock_reports_v2 where prior_report_id=r.id) then raise exception 'A later report carries this stock forward. Restore or keep this report in Recycle Bin.';end if;
 if exists(select 1 from public.physical_stock_movements_v1 a join public.physical_stock_movements_v1 b on b.id=a.replaces_id where b.report_id=r.id and a.report_id<>r.id) then raise exception 'Another report references these transactions';end if;
 delete from public.physical_stock_counts_v1 where report_id=r.id;
 delete from public.physical_stock_movements_v1 where report_id=r.id;
 delete from public.physical_stock_reports_v2 where id=r.id;
 raise log 'BB_PSC_PURGED report=% number=% admin=%',p_report,r.report_no,auth.uid();
 return p_report;
end $$;
revoke all on function public.bb_psc_recycle_v2(text),public.bb_psc_restore_closed_v2(uuid,text,timestamptz),public.bb_psc_purge_closed_v2(uuid,text,timestamptz,text) from public,anon,authenticated;
grant execute on function public.bb_psc_recycle_v2(text),public.bb_psc_restore_closed_v2(uuid,text,timestamptz),public.bb_psc_purge_closed_v2(uuid,text,timestamptz,text) to authenticated;
commit;
