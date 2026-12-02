-- Independent physical stock notebook. No accounting stock, costs, invoices or journal writes.
begin;
create table public.physical_stock_movements_v1 (
 id uuid primary key, location_code text not null references public.locations(location_code),
 working_date date not null, movement_type text not null check (movement_type in ('in','out','add')),
 reference text not null check (length(btrim(reference)) between 1 and 2000),
 lines jsonb not null check (jsonb_typeof(lines)='array' and jsonb_array_length(lines)>0),
 created_by uuid not null, created_at timestamptz not null default clock_timestamp(),
 voided_by uuid, voided_at timestamptz, void_reason text,
 replaces_id uuid references public.physical_stock_movements_v1(id)
);
create index physical_stock_movements_location_date_v1 on public.physical_stock_movements_v1(location_code,working_date);
create table public.physical_stock_counts_v1 (
 id uuid primary key, location_code text not null references public.locations(location_code),
 working_date date not null, ledger_version text not null, counted jsonb not null,
 expected jsonb not null, explanation text not null default '',
 created_by uuid not null, created_at timestamptz not null default clock_timestamp()
);
create index physical_stock_counts_location_date_v1 on public.physical_stock_counts_v1(location_code,working_date,created_at desc);
alter table public.physical_stock_movements_v1 enable row level security;
alter table public.physical_stock_counts_v1 enable row level security;
revoke all on public.physical_stock_movements_v1,public.physical_stock_counts_v1 from public,anon,authenticated;
insert into public.app_module_catalog(module_key,module_group,module_name,description,sort_order,allow_create,allow_edit,allow_approve,permission_level,route_key,route_action,menu_path,backend_module_keys)
values ('route.physical-stock-control','Stock Control','Physical Stock Control','Independent physical stock notebook',90,true,true,false,'ROUTE','physical-stock-control','view','Stock Control > Physical Stock Control','{}')
on conflict(module_key) do nothing;

-- Server-side access checks, even for direct RPC calls. Internal helpers are not callable by clients.
create function public.bb_psc_allowed_v1(p_action text,p_location text default null)
returns boolean language sql stable security invoker set search_path='' as $$
 select auth.uid() is not null and
 (public.bb_is_admin() or (public.bb_has_module_access('route.physical-stock-control','view') and public.bb_has_module_access('route.physical-stock-control',p_action)))
 and (p_location is null or public.bb_is_admin() or public.bb_has_location_access(p_location))
$$;
revoke all on function public.bb_psc_allowed_v1(text,text) from public,anon,authenticated;
create function public.bb_psc_version_v1(p_location text,p_date date)
returns text language sql stable security invoker set search_path='' as $$
 select md5(coalesce(string_agg(id::text||':'||coalesce(voided_at::text,''),',' order by id),''))
 from public.physical_stock_movements_v1 where location_code=p_location and working_date<=p_date
$$;
revoke all on function public.bb_psc_version_v1(text,date) from public,anon,authenticated;
create function public.bb_psc_summary_v1(p_location text,p_date date)
returns table(product_code text, opening numeric, stock_in numeric, stock_out numeric, additional numeric, closing numeric)
language sql stable security invoker set search_path='' as $$
 select l->>'product_code',
 coalesce(sum(case when m.movement_type='out' then -(l->>'qty')::numeric else (l->>'qty')::numeric end) filter(where m.working_date<p_date),0),
 coalesce(sum((l->>'qty')::numeric) filter(where m.working_date=p_date and m.movement_type='in'),0),
 coalesce(sum((l->>'qty')::numeric) filter(where m.working_date=p_date and m.movement_type='out'),0),
 coalesce(sum((l->>'qty')::numeric) filter(where m.working_date=p_date and m.movement_type='add'),0),
 coalesce(sum(case when m.movement_type='out' then -(l->>'qty')::numeric else (l->>'qty')::numeric end),0)
 from public.physical_stock_movements_v1 m cross join lateral jsonb_array_elements(m.lines) l
 where m.location_code=p_location and m.working_date<=p_date and m.voided_at is null
 group by l->>'product_code'
 having coalesce(sum(case when m.working_date<p_date then (case when m.movement_type='out' then -(l->>'qty')::numeric else (l->>'qty')::numeric end) else 0 end),0)<>0 or bool_or(m.working_date=p_date)
$$;
revoke all on function public.bb_psc_summary_v1(text,date) from public,anon,authenticated;

create function public.bb_psc_bootstrap_v1() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not public.bb_psc_allowed_v1('view') then raise exception 'Access denied'; end if;
 return jsonb_build_object(
 'locations',coalesce((select jsonb_agg(jsonb_build_object('code',location_code,'name',location_name) order by location_name) from public.locations where active and public.bb_psc_allowed_v1('view',location_code)),'[]'::jsonb),
 'products',coalesce((select jsonb_agg(jsonb_build_object('code',product_code,'name',product_name,'unit',unit,'active',active) order by product_name) from public.products where track_stock),'[]'::jsonb),
 'canCreate',public.bb_psc_allowed_v1('create'),'canEdit',public.bb_psc_allowed_v1('edit'),
 'today',(now() at time zone 'Asia/Phnom_Penh')::date);
end $$;

create function public.bb_psc_day_v1(p_location text,p_date date) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if p_location is null or p_date is null or not public.bb_psc_allowed_v1('view',p_location) then raise exception 'Access denied'; end if;
 return jsonb_build_object(
 'version',public.bb_psc_version_v1(p_location,p_date),
 'summary',coalesce((select jsonb_agg(to_jsonb(s) order by s.product_code) from public.bb_psc_summary_v1(p_location,p_date) s),'[]'::jsonb),
 'records',coalesce((select jsonb_agg(to_jsonb(m) order by created_at,id) from public.physical_stock_movements_v1 m where location_code=p_location and working_date=p_date),'[]'::jsonb),
 'counts',coalesce((select jsonb_agg(to_jsonb(c) order by created_at desc) from public.physical_stock_counts_v1 c where location_code=p_location and working_date=p_date),'[]'::jsonb));
end $$;

create function public.bb_psc_save_v1(p_id uuid,p_location text,p_date date,p_type text,p_reference text,p_lines jsonb,p_replace uuid default null,p_reason text default null) returns uuid
language plpgsql security definer set search_path='' as $$
declare n int; old_row public.physical_stock_movements_v1%rowtype;
begin
 if p_location is null or p_date is null or p_id is null or not public.bb_psc_allowed_v1(case when p_replace is null then 'create' else 'edit' end,p_location) then raise exception 'Access denied'; end if;
 if p_date>(now() at time zone 'Asia/Phnom_Penh')::date or p_type not in ('in','out','add') or nullif(btrim(p_reference),'') is null or length(p_reference)>2000 then raise exception 'Invalid date, type or reference'; end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 if exists(select 1 from public.physical_stock_movements_v1 where id=p_id and created_by=auth.uid() and location_code=p_location and working_date=p_date and movement_type=p_type and reference=btrim(p_reference) and lines=p_lines and replaces_id is not distinct from p_replace) then return p_id; end if;
 if jsonb_typeof(p_lines) is distinct from 'array' or jsonb_array_length(p_lines) not between 1 and 500 then raise exception 'Select products'; end if;
 select count(distinct l->>'product_code') into n from jsonb_array_elements(p_lines) l;
 if n<>jsonb_array_length(p_lines) or exists(select 1 from jsonb_array_elements(p_lines) l where jsonb_typeof(l->'qty') is distinct from 'number' or (l->>'qty')::numeric<=0 or (l->>'qty')::numeric>1000000000 or not exists(select 1 from public.products p where p.product_code=l->>'product_code' and p.track_stock and (p.active or p_replace is not null))) then raise exception 'Invalid or duplicate product/quantity'; end if;
 if p_replace is not null then
  select * into old_row from public.physical_stock_movements_v1 where id=p_replace and location_code=p_location and working_date=p_date and voided_at is null for update;
  if not found or nullif(btrim(p_reason),'') is null then raise exception 'Correction requires original transaction and reason'; end if;
  update public.physical_stock_movements_v1 set voided_at=clock_timestamp(),voided_by=auth.uid(),void_reason=btrim(p_reason) where id=p_replace;
 end if;
 insert into public.physical_stock_movements_v1(id,location_code,working_date,movement_type,reference,lines,created_by,replaces_id) values(p_id,p_location,p_date,p_type,btrim(p_reference),p_lines,auth.uid(),p_replace);
 return p_id;
end $$;

create function public.bb_psc_void_v1(p_id uuid,p_location text,p_reason text) returns void language plpgsql security definer set search_path='' as $$
begin
 if p_location is null or not public.bb_psc_allowed_v1('edit',p_location) then raise exception 'Access denied'; end if;
 if nullif(btrim(p_reason),'') is null then raise exception 'Reason required'; end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 update public.physical_stock_movements_v1 set voided_at=clock_timestamp(),voided_by=auth.uid(),void_reason=btrim(p_reason) where id=p_id and location_code=p_location and voided_at is null;
 if not found then raise exception 'Transaction unavailable'; end if;
end $$;

create function public.bb_psc_count_v1(p_id uuid,p_location text,p_date date,p_version text,p_counts jsonb,p_note text) returns uuid language plpgsql security definer set search_path='' as $$
declare expected jsonb; different boolean;
begin
 if p_location is null or p_date is null or p_id is null or not public.bb_psc_allowed_v1('create',p_location) then raise exception 'Access denied'; end if;
 if p_date>(now() at time zone 'Asia/Phnom_Penh')::date then raise exception 'Invalid date'; end if;
 perform pg_advisory_xact_lock(hashtextextended('physical-stock:'||p_location,0));
 if exists(select 1 from public.physical_stock_counts_v1 where id=p_id and location_code=p_location and working_date=p_date and created_by=auth.uid() and ledger_version=p_version and counted=p_counts and explanation=coalesce(btrim(p_note),'')) then return p_id; end if;
 if p_version is distinct from public.bb_psc_version_v1(p_location,p_date) then raise exception 'Stock changed. Reload and verify again.'; end if;
 if jsonb_typeof(p_counts) is distinct from 'object' then raise exception 'Invalid count'; end if;
 select coalesce(jsonb_object_agg(s.product_code,s.closing),'{}'::jsonb) into expected from public.bb_psc_summary_v1(p_location,p_date) s;
 if exists(select 1 from jsonb_object_keys(expected) k where not p_counts ? k) or exists(select 1 from jsonb_each(p_counts) e where jsonb_typeof(e.value)<>'number' or (e.value::text)::numeric<0 or (e.value::text)::numeric>1000000000 or not exists(select 1 from public.products p where p.product_code=e.key and p.track_stock)) then raise exception 'Count every listed product, including zero'; end if;
 select exists(select 1 from jsonb_each(p_counts) e where (e.value::text)::numeric<>coalesce((expected->>e.key)::numeric,0)) into different;
 if different and nullif(btrim(p_note),'') is null then raise exception 'Explain differences'; end if;
 insert into public.physical_stock_counts_v1(id,location_code,working_date,ledger_version,counted,expected,explanation,created_by) values(p_id,p_location,p_date,p_version,p_counts,expected,coalesce(btrim(p_note),''),auth.uid());
 return p_id;
end $$;
revoke all on function public.bb_psc_bootstrap_v1(),public.bb_psc_day_v1(text,date),public.bb_psc_save_v1(uuid,text,date,text,text,jsonb,uuid,text),public.bb_psc_void_v1(uuid,text,text),public.bb_psc_count_v1(uuid,text,date,text,jsonb,text) from public,anon,authenticated;
grant execute on function public.bb_psc_bootstrap_v1(),public.bb_psc_day_v1(text,date),public.bb_psc_save_v1(uuid,text,date,text,text,jsonb,uuid,text),public.bb_psc_void_v1(uuid,text,text),public.bb_psc_count_v1(uuid,text,date,text,jsonb,text) to authenticated;
commit;
