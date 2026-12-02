begin;
-- Read-only product availability filter. Does not copy or modify accounting stock.
create function public.bb_psc_opening_products_v2(p_location text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if p_location is null or not public.bb_psc_allowed_v1('create',p_location) then raise exception 'Access denied'; end if;
 if not exists(select 1 from public.locations where location_code=p_location and active) then raise exception 'Invalid location'; end if;
 return coalesce((select jsonb_agg(b.product_code order by b.product_code)
 from public.bb_stock_balance_zero_cost_v1_internal() b
 join public.products p on p.product_code=b.product_code
 where p.active and p.track_stock and coalesce(b.warehouse_purchased,0)+coalesce(b.warehouse_zero_cost,0)>0),'[]'::jsonb);
end $$;
revoke all on function public.bb_psc_opening_products_v2(text) from public,anon,authenticated;
grant execute on function public.bb_psc_opening_products_v2(text) to authenticated;
commit;
