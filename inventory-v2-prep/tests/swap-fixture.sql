-- Extend the synthetic excerpt AFTER the existing exact-source tests.
alter table public.products add column product_name text,add column unit text,add column active boolean,add column track_stock boolean,add column item_type text;
alter table public.stock_activity add column product_name_snapshot text,add column unit_snapshot text,add column source_name text,add column location_name_snapshot text;
create table public.locations(location_code text primary key,location_name text,active boolean);
create function public.bb_stock_ready_internal() returns boolean language sql stable as $$select true$$;
create function public.bb_stock_average_cost_internal(text) returns numeric language sql stable as $$select 5::numeric$$;
create function public.bb_stock_touch_revision_internal() returns text language sql as $$select 'fixture-rev'::text$$;
create function public.bb_next_prefixed_id(p_table regclass,p_column text,p_prefix text,p_width int) returns text language plpgsql as $$
declare result text;begin
 execute format('select %L||lpad((coalesce(max(nullif(regexp_replace(%I,''[^0-9]'','''',''g''),'''')::integer),0)+1)::text,%s,''0'') from %s',p_prefix||'-',p_column,p_width,p_table) into result;
 return result;
end $$;
