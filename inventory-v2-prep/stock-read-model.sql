-- Candidate only. Authorized existing RPCs invoke these private V2 read models.
begin;
create function bb_inventory_v2.live_stock_payload(p_revision text)
returns jsonb language sql stable security invoker set search_path='' as $$
 with good as (
  select product_code,sum(qty) filter(where scope_key like 'W:%') wh_qty,
   sum(qty) filter(where scope_key like 'B:%') batch_qty,
   sum(value_usd) filter(where scope_key like 'W:%') wh_value,
   sum(value_usd) filter(where scope_key like 'B:%') batch_value
  from bb_inventory_v2.stock_scope_rows() group by product_code
 ), damaged as (
  select product_code,sum(qty) qty,sum(value_usd) val from bb_inventory_v2.pool where pool_key like 'D:%' group by product_code
 ), dates as (
  select product_code,case when scope_key like 'D:HELD:%' then 'HELD' else left(scope_key,1) end scope_type,expiry_key,sum(qty) qty
  from bb_inventory_v2.lot where qty>0 group by 1,2,3
 ), expiry as (
  select product_code,jsonb_agg(jsonb_build_object('scope',scope_type,'expiryDate',coalesce(nullif(expiry_key,'infinity'::date)::text,'unknown'),'qty',qty) order by scope_type,expiry_key) lots
  from dates group by product_code
 ), row_data as (
  select pr.product_code,pr.product_name,coalesce(pr.unit,'') unit,
   coalesce(g.wh_qty,0) wq,coalesce(g.batch_qty,0) bq,coalesce(g.wh_value,0) wv,coalesce(g.batch_value,0) bv,
   coalesce(d.qty,0) dq,coalesce(d.val,0) dv,
   case when p.qty>0 then round(p.value_usd/p.qty,6) end avg_cost,coalesce(e.lots,'[]'::jsonb) lots
  from public.products pr left join good g using(product_code) left join damaged d using(product_code)
  left join bb_inventory_v2.pool p on p.product_code=pr.product_code and p.pool_key='GOOD'
  left join expiry e on e.product_code=pr.product_code
  where (coalesce(pr.active,true) and coalesce(pr.track_stock,true) and upper(coalesce(pr.item_type,'PRODUCT'))='PRODUCT')
   or g.product_code is not null or d.product_code is not null
 )
 select jsonb_build_object('success',true,'inventoryCostVersion',2,'version','UNIFIED-INVENTORY-V2','valuationMethod','PERPETUAL_WEIGHTED_AVERAGE_COST',
  'revision',p_revision,'generatedAt',to_char(now() at time zone 'Asia/Phnom_Penh','YYYY-MM-DD HH24:MI:SS'),
  'products',coalesce(jsonb_agg(jsonb_build_object('productCode',product_code,'productName',product_name,'unit',unit,
   'warehouseQty',wq,'batchQty',bq,'goodQty',wq+bq,'damagedQty',dq,'warehouseValue',wv,'batchValue',bv,
   'goodValue',wv+bv,'damageValue',dv,'averageCost',avg_cost,'expiryLots',lots) order by product_name,product_code),'[]'::jsonb),
  'totals',jsonb_build_object('warehouseQty',coalesce(sum(wq),0),'batchQty',coalesce(sum(bq),0),'goodQty',coalesce(sum(wq+bq),0),
   'damagedQty',coalesce(sum(dq),0),'warehouseValue',coalesce(sum(wv),0),'batchValue',coalesce(sum(bv),0),
   'goodValue',coalesce(sum(wv+bv),0),'damageValue',coalesce(sum(dv),0))) from row_data
$$;

-- Existing adjustment snapshot supplies authorized warehouse and active
-- product catalogue. No legacy average or zero-class controls in V2.
create function bb_inventory_v2.adjustment_products(p_location text)
returns jsonb language sql stable security invoker set search_path='' as $$
 with scope as (
  select product_code,qty,value_usd from bb_inventory_v2.stock_scope_rows() where scope_key='W:'||p_location
 ), dates as (
  select product_code,jsonb_agg(jsonb_build_object('expiryDate',coalesce(expiry_date::text,'unknown'),'qty',qty)
   order by expiry_date nulls last) lots from bb_inventory_v2.stock_expiry_rows() where scope_key='W:'||p_location group by product_code
 )
 select coalesce(jsonb_agg(jsonb_build_object('productCode',pr.product_code,'productName',pr.product_name,
   'category',coalesce(pr.category,''),'unit',coalesce(pr.unit,''),'barcode',coalesce(pr.barcode,''),
   'warehouseQty',coalesce(s.qty,0),'stockValue',coalesce(s.value_usd,0),
   'averageCost',case when p.qty>0 then round(p.value_usd/p.qty,6) end,'expiryLots',coalesce(d.lots,'[]'::jsonb))
   order by pr.product_name,pr.product_code),'[]'::jsonb)
 from public.products pr left join scope s using(product_code)
 left join bb_inventory_v2.pool p on p.product_code=pr.product_code and p.pool_key='GOOD'
 left join dates d on d.product_code=pr.product_code
 where coalesce(pr.active,true) and coalesce(pr.track_stock,true) and upper(coalesce(pr.item_type,'PRODUCT'))='PRODUCT'
$$;

-- Keep previous batch fields (issued/sold/back/damage, invoices, permission
-- and close eligibility). Open batch stock must match its approved snapshot.
create function bb_inventory_v2.batch_detail(p_batch jsonb)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare id text:=p_batch->>'batchId'; item jsonb; row_qty numeric; result jsonb:='[]'; lot_rows jsonb; val numeric; avg_cost numeric;
begin
 if upper(p_batch->>'status') in ('CLOSED','CANCELLED','CANCELED') then return p_batch;end if;
 if exists(select 1 from bb_inventory_v2.stock_scope_rows() s where s.scope_key='B:'||id and not exists(
     select 1 from jsonb_array_elements(p_batch->'lines') x where x->>'productCode'=s.product_code)) then
  raise exception 'Unified batch product differs from legacy snapshot';end if;
 for item in select value from jsonb_array_elements(p_batch->'lines') loop
  select coalesce(sum(l.qty),0),coalesce(jsonb_agg(jsonb_build_object('expiryDate',coalesce(l.expiry_date::text,'unknown'),'qty',l.qty) order by l.expiry_date nulls last),'[]'::jsonb)
  into row_qty,lot_rows from bb_inventory_v2.stock_expiry_rows() l where l.scope_key='B:'||id and l.product_code=item->>'productCode';
  if row_qty is distinct from (item->>'remainingQty')::numeric then raise exception 'Unified batch balance differs for %',item->>'productCode';end if;
  select r.value_usd,r.average_cost into val,avg_cost from bb_inventory_v2.stock_scope_rows() r where r.scope_key='B:'||id and r.product_code=item->>'productCode';
  result:=result||jsonb_build_array(item||jsonb_build_object('expiryLots',lot_rows,'inventoryValue',coalesce(val,0),'averageCost',avg_cost));
 end loop;
 return p_batch||jsonb_build_object('inventoryCostVersion',2,'lines',result);
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
