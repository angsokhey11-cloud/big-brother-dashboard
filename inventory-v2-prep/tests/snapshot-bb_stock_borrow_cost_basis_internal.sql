CREATE OR REPLACE FUNCTION public.bb_stock_borrow_cost_basis_internal(p_product_code text)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_cost numeric;
begin
  v_cost:=public.bb_stock_average_cost_internal(p_product_code);

  if coalesce(v_cost,0)<=0 then
    select a.unit_cost
    into v_cost
    from public.stock_activity a
    where a.product_code=p_product_code
      and coalesce(a.unit_cost,0)>0
      and upper(coalesce(a.movement_type,'')) in ('PURCHASE','PURCHASE_RECEIVE')
    order by coalesce(a.source_created_at,a.created_at) desc,
             a.created_at desc,
             a.transaction_id desc
    limit 1;
  end if;

  return round(coalesce(v_cost,0),6);
end;
$function$
