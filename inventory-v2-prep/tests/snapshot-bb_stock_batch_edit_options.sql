CREATE OR REPLACE FUNCTION public.bb_stock_batch_edit_options(p_batch_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_batch public.stock_batches%rowtype;
  v_warehouse_code text;
  v_items jsonb;
  v_products jsonb;
begin
  if not public.bb_is_active_user()
     or not public.bb_has_module_access('Stock Management','edit') then
    raise exception 'Batch Edit access denied';
  end if;

  if not public.bb_stock_ready_internal() then
    raise exception 'Stock Supabase cutover is not ready yet';
  end if;

  select *
  into v_batch
  from public.stock_batches
  where batch_id=trim(coalesce(p_batch_id,''));

  if not found then
    raise exception 'Batch % was not found',trim(coalesce(p_batch_id,''));
  end if;

  if upper(coalesce(v_batch.status,'')) in ('CLOSED','CANCELLED','CANCELED') then
    raise exception 'Batch % is closed/cancelled and cannot be edited',v_batch.batch_id;
  end if;

  if not public.bb_has_location_access(v_batch.location_code) then
    raise exception 'Batch Location access denied';
  end if;

  select a.from_location_code
  into v_warehouse_code
  from public.stock_activity a
  where a.batch_id=v_batch.batch_id
    and upper(coalesce(a.movement_type,''))='BATCH_STOCK'
    and upper(coalesce(a.from_bucket,'')) in ('WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST')
    and nullif(trim(coalesce(a.from_location_code,'')),'') is not null
  order by a.created_at,a.transaction_id
  limit 1;

  v_warehouse_code:=coalesce(
    nullif(trim(coalesce(v_warehouse_code,'')),''),
    public.bb_stock_default_warehouse_internal()
  );

  if not public.bb_has_location_access(v_warehouse_code) then
    raise exception 'Warehouse Location access denied';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'productCode',i.product_code,
        'productName',coalesce(i.product_name_snapshot,p.product_name,i.product_code),
        'unit',coalesce(i.unit_snapshot,p.unit,''),
        'purchasedIssuedQty',i.purchased_issued_qty,
        'zeroCostIssuedQty',i.zero_cost_issued_qty,
        'issuedQty',i.issued_qty,
        'purchasedRemainingQty',i.purchased_pending_qty_snapshot,
        'zeroCostRemainingQty',i.zero_cost_pending_qty_snapshot,
        'remainingQty',i.pending_qty_snapshot,
        'minimumPurchasedQty',greatest(i.purchased_issued_qty-i.purchased_pending_qty_snapshot,0),
        'minimumZeroCostQty',greatest(i.zero_cost_issued_qty-i.zero_cost_pending_qty_snapshot,0),
        'consumedQty',greatest(i.issued_qty-i.pending_qty_snapshot,0),
        'canRemove',greatest(i.issued_qty-i.pending_qty_snapshot,0)<=0.000001
      )
      order by p.sort_order nulls last,coalesce(i.product_name_snapshot,p.product_name,i.product_code),i.product_code
    ),
    '[]'::jsonb
  )
  into v_items
  from public.stock_batch_items i
  left join public.products p on p.product_code=i.product_code
  where i.batch_id=v_batch.batch_id;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'productCode',p.product_code,
        'productName',p.product_name,
        'unit',coalesce(p.unit,''),
        'warehousePurchasedQty',coalesce(bal.warehouse_purchased,0),
        'warehouseZeroCostQty',coalesce(bal.warehouse_zero_cost,0)
      )
      order by p.sort_order,p.product_name,p.product_code
    ),
    '[]'::jsonb
  )
  into v_products
  from public.products p
  left join public.bb_stock_balance_zero_cost_v1_internal() bal on bal.product_code=p.product_code
  where coalesce(p.active,true)=true
    and coalesce(p.track_stock,true)=true
    and upper(coalesce(p.item_type,'PRODUCT'))='PRODUCT';

  return jsonb_build_object(
    'success',true,
    'version','BATCH-EDIT-V1',
    'batch',jsonb_build_object(
      'batchId',v_batch.batch_id,
      'batchDate',v_batch.batch_date::text,
      'sellingDateFrom',v_batch.selling_date_from::text,
      'sellingDateTo',v_batch.selling_date_to::text,
      'salesmanStaffId',coalesce(v_batch.salesman_staff_id,''),
      'salesmanName',coalesce(v_batch.salesman_name_snapshot,''),
      'locationCode',coalesce(v_batch.location_code,''),
      'locationName',coalesce(v_batch.location_name_snapshot,v_batch.location_code,''),
      'status',coalesce(v_batch.status,''),
      'warehouseLocationCode',v_warehouse_code
    ),
    'items',v_items,
    'products',v_products
  );
end;
$function$
