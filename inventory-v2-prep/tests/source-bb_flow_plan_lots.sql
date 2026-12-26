CREATE OR REPLACE FUNCTION public.bb_flow_plan_lots(p_source text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare loc text; result jsonb;
begin
 if auth.uid() is null or public.bb_is_active_user() is not true or public.bb_stock_keyin_route_access('view') is not true then raise exception 'Stock access denied';end if;
 if left(p_source,2)='B:' then
 select location_code into loc from public.stock_batches where batch_id=substr(p_source,3) and upper(status)='OPEN';
 elsif left(p_source,2)='W:' then loc:=substr(p_source,3);end if;
 if nullif(loc,'') is null or public.bb_has_location_access(loc) is not true then raise exception 'Source unavailable or access denied';end if;
 with live as (
 select i.product_code, greatest(i.purchased_pending_qty_snapshot,0) p,greatest(i.zero_cost_pending_qty_snapshot,0) z from public.stock_batch_items i where left(p_source,2)='B:' and i.batch_id=substr(p_source,3)
 union all select w.product_code,greatest(w.warehouse_good,0),greatest(w.warehouse_zero_cost,0) from public.bb_stock_product_rows_zero_cost_v1_internal() w where left(p_source,2)='W:'
 ), net as (
 select e.product_code,e.expiry_date,sum(case when e.dst=p_source then qty else 0 end-case when e.src=p_source then qty else 0 end) qty
 from public.bb_flow_expiry e where e.dst=p_source or e.src=p_source group by 1,2
 ), capped as (
 select n.product_code,n.expiry_date,least(n.qty,greatest(0,l.p+l.z-coalesce(sum(n.qty) over(partition by n.product_code order by n.expiry_date desc nulls last rows between unbounded preceding and 1 preceding),0))) qty
 from net n join live l using(product_code) where n.qty>0
 ), groups as (
 select product_code,jsonb_agg(jsonb_build_object('expiryDate',coalesce(expiry_date::text,'unknown'),'qty',qty) order by expiry_date) lots from capped where qty>0 group by 1
 )
 select coalesce(jsonb_object_agg(l.product_code,jsonb_build_object('purchased',l.p,'zero',l.z,'lots',coalesce(g.lots,'[]'::jsonb))),'{}'::jsonb) into result from live l left join groups g using(product_code) where l.p+l.z>0;
 return result;
end $function$
