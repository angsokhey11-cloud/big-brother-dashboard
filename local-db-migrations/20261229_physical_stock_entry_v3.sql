-- PSC-only metadata and compatible entry endpoint. Legacy clients retain the existing endpoint.
alter table public.physical_stock_movements_v1 add column customer_name text check (customer_name is null or length(customer_name) between 1 and 300);
CREATE OR REPLACE FUNCTION public.bb_psc_save_entry_v2(p_report uuid, p_id uuid, p_location text, p_date date, p_type text, p_reference text, p_customer text, p_lines jsonb, p_replace uuid DEFAULT NULL::uuid, p_reason text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n int; old_row public.physical_stock_movements_v1%rowtype; invoice_key text; customer text:=nullif(btrim(p_customer),'');
begin
 if p_location is null or p_date is null or p_id is null or not public.bb_psc_allowed_v1(case when p_replace is null then 'create' else 'edit' end,p_location) then raise exception 'Access denied'; end if;
 if p_type is null or p_date>(now() at time zone 'Asia/Phnom_Penh')::date or p_type not in ('in','out','add') or nullif(btrim(p_reference),'') is null or length(p_reference)>2000 or length(customer)>300 then raise exception 'Invalid date, type or reference'; end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 perform public.bb_psc_require_active_v2(p_report,p_location,p_date);
 if exists(select 1 from public.physical_stock_movements_v1 where id=p_id and report_id=p_report and created_by=auth.uid() and location_code=p_location and working_date=p_date and movement_type=p_type and reference=btrim(p_reference) and customer_name is not distinct from customer and lines=p_lines and replaces_id is not distinct from p_replace) then return p_id; end if;
 if p_type in ('in','out','add') then
  invoice_key:=public.bb_psc_invoice_key_v2(btrim(p_reference));
  if invoice_key is null then raise exception 'សូមបញ្ចូលលេខវិក្កយបត្រឱ្យបានត្រឹមត្រូវ។' using errcode='P0001',detail='BB_PSC_INVOICE_REQUIRED';end if;
  if exists(select 1 from public.physical_stock_movements_v1 m where m.report_id=p_report and m.movement_type=p_type and m.voided_at is null and m.id is distinct from p_replace and public.bb_psc_invoice_key_v2(m.reference)=invoice_key) then
   raise exception 'លេខវិក្កយបត្រនេះមានរួចហើយក្នុងរបាយការណ៍ស្តុកនេះ។ សូមពិនិត្យលេខវិក្កយបត្រម្តងទៀត។' using errcode='P0001',detail='BB_PSC_DUPLICATE_INVOICE';
  end if;
 end if;
 if jsonb_typeof(p_lines) is distinct from 'array' or jsonb_array_length(p_lines) not between 1 and 500 then raise exception 'Select products'; end if;
 select count(distinct l->>'product_code') into n from jsonb_array_elements(p_lines) l;
 if n<>jsonb_array_length(p_lines) or exists(select 1 from jsonb_array_elements(p_lines) l where jsonb_typeof(l->'qty') is distinct from 'number' or (l->>'qty')::numeric<=0 or (l->>'qty')::numeric>1000000000 or not exists(select 1 from public.products p where p.product_code=l->>'product_code' and p.track_stock and (p.active or p_replace is not null))) then raise exception 'Invalid or duplicate product/quantity'; end if;
 if p_replace is not null then
  select * into old_row from public.physical_stock_movements_v1 where id=p_replace and report_id=p_report and location_code=p_location and working_date=p_date and movement_type=p_type and voided_at is null for update;
  if not found or nullif(btrim(p_reason),'') is null then raise exception 'Correction requires original transaction and reason'; end if;
  update public.physical_stock_movements_v1 set voided_at=clock_timestamp(),voided_by=auth.uid(),void_reason=btrim(p_reason) where id=p_replace;
 end if;
 insert into public.physical_stock_movements_v1(id,location_code,working_date,movement_type,reference,customer_name,lines,created_by,replaces_id,report_id) values(p_id,p_location,p_date,p_type,btrim(p_reference),customer,p_lines,auth.uid(),p_replace,p_report);
 return p_id;
end $function$
;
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
 'products',coalesce((select jsonb_agg(jsonb_build_object('code',p.product_code,'name',p.product_name,'unit',p.unit,'active',p.active,'packQty',u.base_qty,'packName',u.selling_unit_name) order by p.sort_order,p.product_name) from public.products p left join lateral (select su.base_qty,su.selling_unit_name from public.product_selling_units su where su.active and su.base_qty>1 and ((su.target_type='PRODUCT' and su.target_code=p.product_code) or (su.target_type='GROUP' and exists(select 1 from public.product_group_mapping m join public.product_groups g on g.group_code=m.group_code and g.active where m.product_code=p.product_code and m.group_code=su.target_code and m.use_group and upper(trim(coalesce(m.status,'ACTIVE')))='ACTIVE'))) order by su.sort_order,su.selling_unit_name,su.selling_unit_id limit 1) u on true where p.track_stock),'[]'::jsonb),
 'userId',auth.uid(),'canDeleteClosed',public.bb_is_admin(),'canClose',public.bb_psc_allowed_v1('approve'),'canCreate',public.bb_psc_allowed_v1('create'),'canEdit',public.bb_psc_allowed_v1('edit'),
 'today',(now() at time zone 'Asia/Phnom_Penh')::date);
end $function$
;
create function public.bb_psc_customers_v2(p_location text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if p_location is null or not public.bb_psc_allowed_v1('view',p_location) then raise exception 'Access denied'; end if;
 return coalesce((select jsonb_agg(name order by name) from (select distinct btrim(customer_name) name from public.customers where active and location_code=p_location and nullif(btrim(customer_name),'') is not null) s),'[]'::jsonb);
end $$;
revoke all on function public.bb_psc_save_entry_v2(uuid,uuid,text,date,text,text,text,jsonb,uuid,text),public.bb_psc_customers_v2(text) from public,anon,authenticated;
grant execute on function public.bb_psc_save_entry_v2(uuid,uuid,text,date,text,text,text,jsonb,uuid,text),public.bb_psc_customers_v2(text) to authenticated;

