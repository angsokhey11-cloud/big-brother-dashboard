-- Read-only production preflight. Run as an authorized operator, never as a client.
begin transaction isolation level repeatable read read only;
-- Same-bucket transfers have a destination batch_id and separate source_id.
with legs as (
 select batch_id,product_code,to_bucket bucket,qty
 from public.stock_activity where to_bucket in ('BATCH_PENDING','BATCH_ZERO_COST')
 union all
 select case when movement_type='BATCH_TRANSFER' and source_entity_type='BATCH_TRANSFER' then source_id else batch_id end,
 product_code,from_bucket,-qty from public.stock_activity where from_bucket in ('BATCH_PENDING','BATCH_ZERO_COST')
), ledger as (
 select batch_id,product_code,sum(qty) qty,
 sum(qty) filter(where bucket='BATCH_PENDING') p,
 sum(qty) filter(where bucket='BATCH_ZERO_COST') z
 from legs group by 1,2
), compare as (
 select coalesce(l.batch_id,i.batch_id) batch_id,coalesce(l.product_code,i.product_code) product_code,
 coalesce(l.qty,0) ledger_qty,coalesce(i.pending_qty_snapshot,0) snapshot_qty,
 coalesce(l.p,0) ledger_p,coalesce(i.purchased_pending_qty_snapshot,0) snapshot_p,
 coalesce(l.z,0) ledger_z,coalesce(i.zero_cost_pending_qty_snapshot,0) snapshot_z
 from ledger l full join public.stock_batch_items i using(batch_id,product_code)
), discrepancies as (
 select c.*,b.status from compare c left join public.stock_batches b using(batch_id)
 where ledger_p<>snapshot_p or ledger_z<>snapshot_z or ledger_qty<0
), transfer_errors as (
 select a.transaction_id from public.stock_activity a
 left join public.stock_batches s on s.batch_id=a.source_id
 left join public.stock_batches d on d.batch_id=a.batch_id
 where movement_type='BATCH_TRANSFER' and
 (s.batch_id is null or d.batch_id is null or s.batch_id=d.batch_id or source_entity_type is distinct from 'BATCH_TRANSFER')
), live as (
 -- Existing warehouse report is company aggregate. The default warehouse is
 -- PP-01 in the examined deployment; do not infer quantities if other warehouse
 -- locations are in use. Check that before approving any opening.
 select 'W:PP-01' src,product_code,warehouse_good+warehouse_zero_cost qty from public.bb_stock_product_rows_zero_cost_v1_internal()
 union all
 select 'B:'||i.batch_id,i.product_code,i.pending_qty_snapshot from public.stock_batch_items i join public.stock_batches b using(batch_id) where b.status='Open'
), net as (
 select src,product_code,expiry_date,sum(qty) qty from (
 select dst src,product_code,expiry_date,qty from public.bb_flow_expiry where dst is not null
 union all select src,product_code,expiry_date,-qty from public.bb_flow_expiry where src is not null
 ) x group by 1,2,3
), grouped as (
 select src,product_code,sum(qty) net_qty,sum(qty) filter(where qty>0) positive_qty,
 sum(qty) filter(where qty<0) negative_qty from net group by 1,2
), expiry_issues as (
 select l.*,g.net_qty,g.positive_qty,g.negative_qty from live l left join grouped g using(src,product_code)
 where l.qty<>coalesce(g.positive_qty,0) or coalesce(g.negative_qty,0)<0
)
select jsonb_build_object(
 'observedAt',now(),
 'openRows',(select count(*) from compare c join public.stock_batches b using(batch_id) where b.status='Open'),
 'openMismatchCount',(select count(*) from discrepancies where status='Open'),
 'closedMismatchCount',(select count(*) from discrepancies where status='Closed'),
 'batchDiscrepancies',(select coalesce(jsonb_agg(to_jsonb(d) order by batch_id,product_code),'[]') from discrepancies d),
 'invalidTransferCount',(select count(*) from transfer_errors),
 'expiryIssues',(select coalesce(jsonb_agg(to_jsonb(e) order by src,product_code),'[]') from expiry_issues e),
 'goodInventoryReportedValue',(select sum(total_value) from public.bb_stock_product_rows_zero_cost_v1_internal()),
 'goodInventoryReportedQty',(select sum(total_good) from public.bb_stock_product_rows_zero_cost_v1_internal()),
 'missingExpiryPostingRows',(select count(*) from public.stock_activity a where movement_type in ('DIRECT_SALE','BATCH_SALE','DIRECT_SALE_RETURN','BATCH_SALE_RETURN','POSTCLOSE_SALE_RETURN','INVOICE_CANCELLATION') and not exists(select 1 from public.bb_flow_expiry e where e.movement_id=a.movement_id)),
 'disclaimer','Preflight diagnostics only; not an approved migration snapshot.'
) as preflight;
rollback;
