CREATE OR REPLACE FUNCTION public.bb_stock_adjustment_snapshot(p_location_code text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_location_code text := coalesce(nullif(trim(coalesce(p_location_code,'')),''), public.bb_stock_default_warehouse_internal());
  v_location_name text;
  v_products jsonb;
  v_locations jsonb;
  v_staff jsonb;
  v_recent jsonb;
begin
  if not public.bb_is_active_user() or not public.bb_stock_keyin_route_access('view') then
    raise exception 'Stock Management access denied';
  end if;

  if not exists(
    select 1 from public.locations l
    where l.location_code=v_location_code and coalesce(l.active,true)=true
  ) then
    raise exception 'Warehouse Location % is not active',v_location_code;
  end if;

  if not public.bb_has_location_access(v_location_code) then
    raise exception 'You do not have access to Warehouse Location %',v_location_code;
  end if;

  select l.location_name into v_location_name
  from public.locations l where l.location_code=v_location_code;

  select coalesce(jsonb_agg(jsonb_build_object(
    'locationCode',l.location_code,
    'locationName',l.location_name
  ) order by l.location_code),'[]'::jsonb)
  into v_locations
  from public.locations l
  where coalesce(l.active,true)=true and public.bb_has_location_access(l.location_code);

  select coalesce(jsonb_agg(jsonb_build_object(
    'staffId',s.staff_id,
    'staffName',s.staff_name,
    'staffCode',coalesce(s.staff_code,''),
    'position',coalesce(s.position,'')
  ) order by s.staff_name,s.staff_id),'[]'::jsonb)
  into v_staff
  from public.staff s
  where lower(coalesce(s.status,'active'))='active';

  with product_balances as (
    select
      p.product_code,
      p.product_name,
      coalesce(p.category,'') as category,
      coalesce(p.unit,'') as unit,
      coalesce(p.barcode,'') as barcode,
      coalesce(sum(
        case when upper(coalesce(a.to_bucket,''))='WAREHOUSE_GOOD' and coalesce(a.to_location_code,a.location_code)=v_location_code then a.qty else 0 end
        -
        case when upper(coalesce(a.from_bucket,''))='WAREHOUSE_GOOD' and coalesce(a.from_location_code,a.location_code)=v_location_code then a.qty else 0 end
      ),0)::numeric as purchased_qty,
      coalesce(sum(
        case when upper(coalesce(a.to_bucket,''))='WAREHOUSE_ZERO_COST' and coalesce(a.to_location_code,a.location_code)=v_location_code then a.qty else 0 end
        -
        case when upper(coalesce(a.from_bucket,''))='WAREHOUSE_ZERO_COST' and coalesce(a.from_location_code,a.location_code)=v_location_code then a.qty else 0 end
      ),0)::numeric as zero_cost_qty,
      public.bb_stock_average_cost_internal(p.product_code) as average_cost
    from public.products p
    left join public.stock_activity a on a.product_code=p.product_code
    where coalesce(p.active,true)=true
      and coalesce(p.track_stock,true)=true
      and upper(coalesce(p.item_type,'PRODUCT'))='PRODUCT'
    group by p.product_code,p.product_name,p.category,p.unit,p.barcode
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'productCode',b.product_code,
    'productName',b.product_name,
    'category',b.category,
    'unit',b.unit,
    'barcode',b.barcode,
    'warehousePurchased',b.purchased_qty,
    'warehouseZeroCost',b.zero_cost_qty,
    'warehousePhysical',b.purchased_qty+b.zero_cost_qty,
    'averageCost',b.average_cost,
    'stockValue',round(b.purchased_qty*b.average_cost,2)
  ) order by b.product_name,b.product_code),'[]'::jsonb)
  into v_products
  from product_balances b;

  with recent as (
    select
      a.movement_id,
      min(a.activity_date) as activity_date,
      max(a.created_at) as created_at,
      max(a.inventory_controller_name_snapshot) as controller_name,
      max(a.location_name_snapshot) as location_name,
      max(a.reference_no) as reference_no,
      max(a.source_name) as reason,
      count(distinct a.product_code) as product_count,
      sum(case when upper(coalesce(a.flow,''))='INFLOW' then a.qty else -a.qty end) as net_qty
    from public.stock_activity a
    where upper(coalesce(a.movement_type,''))='STOCK_ADJUSTMENT'
    group by a.movement_id
    order by max(a.created_at) desc
    limit 12
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'movementId',r.movement_id,
    'activityDate',r.activity_date::text,
    'createdAt',to_char(r.created_at at time zone 'Asia/Phnom_Penh','YYYY-MM-DD HH24:MI:SS'),
    'controllerName',coalesce(r.controller_name,''),
    'locationName',coalesce(r.location_name,''),
    'referenceNo',coalesce(r.reference_no,''),
    'reason',coalesce(r.reason,''),
    'productCount',r.product_count,
    'netQty',r.net_qty
  ) order by r.created_at desc),'[]'::jsonb)
  into v_recent
  from recent r;

  return jsonb_build_object(
    'success',true,
    'locationCode',v_location_code,
    'locationName',coalesce(v_location_name,v_location_code),
    'locations',v_locations,
    'staff',v_staff,
    'products',v_products,
    'recent',v_recent,
    'generatedAt',to_char(now() at time zone 'Asia/Phnom_Penh','YYYY-MM-DD HH24:MI:SS')
  );
end;
$function$
