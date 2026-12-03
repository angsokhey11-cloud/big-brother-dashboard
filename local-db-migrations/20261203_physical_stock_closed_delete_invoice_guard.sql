begin;
-- Local/Cloud sync parity: deletion is a retained tombstone, not a row removal.
alter table public.physical_stock_reports_v2
 add column deleted_at timestamptz,
 add column deleted_by uuid,
 add column delete_reason text;
alter table public.physical_stock_reports_v2 add constraint physical_stock_report_delete_audit_v2
 check ((deleted_at is null and deleted_by is null and delete_reason is null)
 or (deleted_at is not null and closed_at is not null and deleted_by is not null
 and delete_reason is not null and length(btrim(delete_reason)) between 1 and 2000));

-- Match the UI prefix and numeric sorting, including zero-padded legacy numbers.
create function public.bb_psc_invoice_key_v2(p_reference text) returns text
language sql immutable security invoker set search_path='' as $$
 select case when m is null then null else coalesce(nullif(ltrim(m[1],'0'),''),'0') end
 from (select regexp_match(p_reference,'^INV[[:space:]]*[:-][[:space:]]*([0-9]{1,40})(?:$|[[:space:],;])','i') m) x
$$;
revoke all on function public.bb_psc_invoice_key_v2(text) from public,anon,authenticated;
CREATE OR REPLACE FUNCTION public.bb_psc_save_v2(p_report uuid, p_id uuid, p_location text, p_date date, p_type text, p_reference text, p_lines jsonb, p_replace uuid DEFAULT NULL::uuid, p_reason text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n int; old_row public.physical_stock_movements_v1%rowtype; invoice_key text;
begin
 if p_location is null or p_date is null or p_id is null or not public.bb_psc_allowed_v1(case when p_replace is null then 'create' else 'edit' end,p_location) then raise exception 'Access denied'; end if;
 if p_type is null or p_date>(now() at time zone 'Asia/Phnom_Penh')::date or p_type not in ('in','out','add') or nullif(btrim(p_reference),'') is null or length(p_reference)>2000 then raise exception 'Invalid date, type or reference'; end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 perform public.bb_psc_require_active_v2(p_report,p_location,p_date);
 if exists(select 1 from public.physical_stock_movements_v1 where id=p_id and report_id=p_report and created_by=auth.uid() and location_code=p_location and working_date=p_date and movement_type=p_type and reference=btrim(p_reference) and lines=p_lines and replaces_id is not distinct from p_replace) then return p_id; end if;
 if p_type='out' then
  invoice_key:=public.bb_psc_invoice_key_v2(btrim(p_reference));
  if invoice_key is null then raise exception 'សូមបញ្ចូលលេខវិក្កយបត្រឱ្យបានត្រឹមត្រូវ។' using errcode='P0001',detail='BB_PSC_INVOICE_REQUIRED';end if;
  if exists(select 1 from public.physical_stock_movements_v1 m where m.report_id=p_report and m.movement_type='out' and m.voided_at is null and m.id is distinct from p_replace and public.bb_psc_invoice_key_v2(m.reference)=invoice_key) then
   raise exception 'លេខវិក្កយបត្រនេះមានរួចហើយក្នុងរបាយការណ៍ស្តុកនេះ។ សូមពិនិត្យលេខវិក្កយបត្រម្តងទៀត។' using errcode='P0001',detail='BB_PSC_DUPLICATE_INVOICE';
  end if;
 end if;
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
end $function$;

CREATE OR REPLACE FUNCTION public.bb_psc_bootstrap_v2()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.bb_psc_allowed_v1('view') then raise exception 'Access denied'; end if;
 return jsonb_build_object(
 'locations',coalesce((select jsonb_agg(jsonb_build_object('code',location_code,'name',location_name) order by location_name) from public.locations where active and public.bb_psc_allowed_v1('view',location_code)),'[]'::jsonb),
 'products',coalesce((select jsonb_agg(jsonb_build_object('code',product_code,'name',product_name,'unit',unit,'active',active) order by product_name) from public.products where track_stock),'[]'::jsonb),
 'canDeleteClosed',public.bb_is_admin(),'canClose',public.bb_psc_allowed_v1('approve'),'canCreate',public.bb_psc_allowed_v1('create'),'canEdit',public.bb_psc_allowed_v1('edit'),
 'today',(now() at time zone 'Asia/Phnom_Penh')::date);
end $function$;

CREATE OR REPLACE FUNCTION public.bb_psc_reports_v2(p_location text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if p_location is null or not public.bb_psc_allowed_v1('view',p_location) then raise exception 'Access denied';end if;
 return coalesce((select jsonb_agg(to_jsonb(r) order by report_no desc) from public.physical_stock_reports_v2 r where location_code=p_location and deleted_at is null),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.bb_psc_report_v2(p_location text, p_report uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.physical_stock_reports_v2%rowtype; d date;
begin
 if p_location is null or p_report is null or p_date is null or not public.bb_psc_allowed_v1('view',p_location) then raise exception 'Access denied';end if;
 select * into r from public.physical_stock_reports_v2 where id=p_report and location_code=p_location and deleted_at is null;
 if not found then raise exception 'Report unavailable';end if;
 d:=coalesce(r.closed_date,(now() at time zone 'Asia/Phnom_Penh')::date);
 return jsonb_build_object('report',to_jsonb(r),'version',public.bb_psc_version_v2(r.id,d),
 'summary',coalesce((select jsonb_agg(to_jsonb(s) order by s.product_code) from public.bb_psc_summary_v2(r.id,d) s),'[]'::jsonb),
 'records',coalesce((select jsonb_agg(to_jsonb(m) order by working_date,created_at,id) from public.physical_stock_movements_v1 m where m.report_id=r.id),'[]'::jsonb),
 'counts',coalesce((select jsonb_agg(to_jsonb(c)||jsonb_build_object('is_current',c.ledger_version=public.bb_psc_version_v2(r.id,c.working_date)) order by working_date desc,created_at desc) from public.physical_stock_counts_v1 c where c.report_id=r.id),'[]'::jsonb),
 'daily',jsonb_build_object('date',p_date,'version',public.bb_psc_version_v2(r.id,p_date),'summary',coalesce((select jsonb_agg(to_jsonb(s) order by s.product_code) from public.bb_psc_summary_v2(r.id,p_date) s),'[]'::jsonb)));
end $function$;
create function public.bb_psc_delete_closed_v2(p_report uuid,p_location text,p_reason text) returns uuid
language plpgsql security definer set search_path='' as $$
declare r public.physical_stock_reports_v2%rowtype;
begin
 if auth.uid() is null or not public.bb_is_admin() then raise exception 'Admin access required'; end if;
 if p_report is null or p_location is null or nullif(btrim(p_reason),'') is null or length(btrim(p_reason))>2000 then raise exception 'Deletion reason required';end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 select * into r from public.physical_stock_reports_v2 where id=p_report and location_code=p_location for update;
 if not found then raise exception 'Report unavailable';end if;
 if r.closed_at is null then raise exception 'Only closed reports can be deleted';end if;
 if r.deleted_at is not null then return p_report;end if;
 update public.physical_stock_reports_v2 set deleted_at=clock_timestamp(),deleted_by=auth.uid(),delete_reason=btrim(p_reason) where id=p_report;
 return p_report;
end $$;
revoke all on function public.bb_psc_delete_closed_v2(uuid,text,text) from public,anon,authenticated;
grant execute on function public.bb_psc_delete_closed_v2(uuid,text,text) to authenticated;
commit;
