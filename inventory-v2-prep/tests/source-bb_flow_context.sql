CREATE OR REPLACE FUNCTION public.bb_flow_context(p_source text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare sid text:=public.bb_actor_staff_id(); loc text; opts jsonb:='{}'; nm text;
begin
 if public.bb_is_active_user() is not true or public.bb_stock_keyin_route_access('create') is not true then raise exception 'Stock access denied'; end if;
 select staff_name into nm from public.staff where staff_id=sid and lower(status)='active';
 if nm is null then raise exception 'Active signed-in staff required';end if;
 if p_source<>'' then
 if left(p_source,2)='B:' then select location_code into loc from public.stock_batches where batch_id=substr(p_source,3);
 elsif left(p_source,2) in ('D:','W:') then loc:=substr(p_source,3);end if;
 if loc is null or public.bb_has_location_access(loc) is not true then raise exception 'Location access denied';end if;
 select coalesce(jsonb_object_agg(product_code,dates),'{}') into opts from (
 select product_code,jsonb_agg(coalesce(expiry_date::text,'unknown') order by expiry_date) dates from (
 select product_code,expiry_date from public.bb_flow_expiry where dst=p_source or src=p_source group by 1,2
 having sum(case when dst=p_source then qty else 0 end-case when src=p_source then qty else 0 end)>0
 ) z group by product_code) j;
 end if;
 return jsonb_build_object('staffId',sid,'staffName',nm,'dates',opts);
end $function$
