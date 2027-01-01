-- Read-only accounting-date quantity reconstruction from the legacy register.
-- This is a diagnostic, NOT a cutover seed. It does not determine historical
-- carrying values, expiry attribution, or held damage. Reject negative scopes
-- and inspect per-SKU/batch evidence before any approved opening import.
-- Change the explicit month boundary in params for the approved transition.
-- Fingerprints cover SKU category quantities and post-boundary legacy activity rows only.
-- They are NOT the approved opening valuation fingerprint or a recovery backup.
with params as (
 select date '2027-01-01' month_start
), reg as (
 select product_code,warehouse_good+warehouse_zero_cost warehouse_qty,damaged damage_qty
 from public.bb_stock_product_rows_zero_cost_v1_internal()
), batches as (
 select i.product_code,sum(i.pending_qty_snapshot) batch_qty
 from public.stock_batch_items i join public.stock_batches b using(batch_id)
 where upper(b.status)='OPEN' group by 1
), m as (
 select a.product_code,a.from_bucket bucket,a.qty from public.stock_activity a cross join params p where a.activity_date>=p.month_start
 union all
 select a.product_code,a.to_bucket,-a.qty from public.stock_activity a cross join params p where a.activity_date>=p.month_start
), d as (
 select product_code,
 coalesce(sum(qty) filter(where bucket in ('WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST')),0) warehouse_delta,
 coalesce(sum(qty) filter(where bucket in ('BATCH_PENDING','BATCH_ZERO_COST')),0) batch_delta,
 coalesce(sum(qty) filter(where bucket='DAMAGED'),0) damage_delta
 from m group by 1
), known_skus as (
 select product_code from reg union select product_code from batches union select product_code from d
), x as (
 select k.product_code,coalesce(r.warehouse_qty,0) warehouse_qty,coalesce(b.batch_qty,0) batch_qty,coalesce(r.damage_qty,0) damage_qty,
 coalesce(r.warehouse_qty,0)+coalesce(d.warehouse_delta,0) opening_warehouse,
 coalesce(b.batch_qty,0)+coalesce(d.batch_delta,0) opening_batch,
 coalesce(r.damage_qty,0)+coalesce(d.damage_delta,0) opening_damage
 from known_skus k left join reg r using(product_code) left join batches b using(product_code) left join d using(product_code)
)
select (select month_start from params) month_start,
 sum(warehouse_qty) current_wh,sum(batch_qty) current_batch,sum(damage_qty) current_damage,
 sum(opening_warehouse) opening_wh,sum(opening_batch) opening_batch,sum(opening_damage) opening_damage,
 count(*) filter(where least(opening_warehouse,opening_batch,opening_damage)<0) negative_skus,
 encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(x) order by product_code)::text,'[]'),'UTF8')),'hex') sku_fingerprint, (select count(*) from public.stock_activity where activity_date>=(select month_start from params)) post_boundary_rows, (select encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(a) order by to_jsonb(a)::text)::text,'[]'),'UTF8')),'hex') from public.stock_activity a where activity_date>=(select month_start from params)) post_boundary_fingerprint, (select to_jsonb(c) from bb_inventory_v2.control c) control from x;
