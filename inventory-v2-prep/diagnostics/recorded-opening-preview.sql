-- Read-only. Builds a draft from the CURRENT system register. No physical count
-- is implied. At actual cutover take the same snapshot after freezing writers.
-- Details are evidence for the reviewed opening document, not new transactions.
begin transaction isolation level repeatable read read only;
with
cfg as (select public.bb_stock_default_warehouse_internal() warehouse),
register as materialized (select * from public.bb_stock_product_rows_zero_cost_v1_internal()),
scope_qty as (
 select 'W:'||c.warehouse scope_key,r.product_code,r.warehouse_good+r.warehouse_zero_cost qty from register r cross join cfg c
 union all select 'B:'||i.batch_id,i.product_code,i.pending_qty_snapshot from public.stock_batch_items i join public.stock_batches h using(batch_id) where upper(h.status)='OPEN'
),
net as (
 select scope_key,product_code,expiry_date,sum(qty) qty from (
 select dst scope_key,product_code,expiry_date,qty from public.bb_flow_expiry where dst is not null
 union all select src,product_code,expiry_date,-qty from public.bb_flow_expiry where src is not null
 ) e group by 1,2,3
),
dated as (
 select s.*,coalesce((select sum(n.qty) from net n where n.scope_key=s.scope_key and n.product_code=s.product_code and n.expiry_date is not null and isfinite(n.expiry_date) and n.qty>0),0) dated_qty
 from scope_qty s
),
-- In an overallocated scope, retain only the lower bound of each recorded
-- positive date after allowing the entire excess to belong to that date.
-- No invented date or arbitrary FEFO consumption of the discrepancy.
known as (
 select s.scope_key,s.product_code,n.expiry_date,greatest(n.qty-greatest(s.dated_qty-s.qty,0),0) qty
 from dated s join net n using(scope_key,product_code)
 where s.qty>0 and n.expiry_date is not null and isfinite(n.expiry_date) and n.qty>0
),
good_lots as (
 select product_code,'GOOD'::text pool_key,scope_key,expiry_date,qty from known where qty>0
 union all
 select s.product_code,'GOOD',s.scope_key,null::date,s.qty-coalesce(k.qty,0)
 from dated s left join (select scope_key,product_code,sum(qty) qty from known group by 1,2) k using(scope_key,product_code)
 where s.qty>coalesce(k.qty,0)
),
good_pools as (
 select s.product_code,'GOOD'::text pool_key,sum(s.qty) qty,r.total_value value_usd
 from scope_qty s left join register r using(product_code) group by 1,2,r.total_value having sum(s.qty)>0
),
damage_remaining as (
 select a.transaction_id,a.movement_id,a.product_code,a.qty original_qty,a.qty-coalesce(c.qty,0) qty,a.line_value,
  'D:'||coalesce(a.to_location_code,a.location_code) scope_key,
  case when a.expiry_date is not null and isfinite(a.expiry_date) then a.expiry_date end expiry_date,
  a.from_bucket in ('WAREHOUSE_ZERO_COST','BATCH_ZERO_COST') free_source,
  'D:OPEN:'||a.transaction_id pool_key
 from public.stock_activity a left join (select damage_transaction_id,sum(allocated_qty) qty from public.stock_damage_clear_allocations group by 1)c on c.damage_transaction_id=a.transaction_id
 where a.movement_type='STOCK_DAMAGE' and a.to_bucket='DAMAGED' and a.qty>coalesce(c.qty,0)
),
damage_paid as (
 select d.*,sum(case when not free_source then qty else 0 end) over(partition by d.product_code order by transaction_id) cum_paid,
 sum(case when not free_source then qty else 0 end) over(partition by d.product_code) total_paid,
 round(greatest(r.damaged-public.bb_stock_damaged_zero_remaining_qty_internal(r.product_code),0)*r.average_cost,2) register_value
 from damage_remaining d left join register r using(product_code)
),
damage_pools as (
 select product_code,pool_key,qty,case when free_source then 0 else round(register_value*cum_paid/nullif(total_paid,0),6)-round(register_value*(cum_paid-qty)/nullif(total_paid,0),6) end value_usd
 from damage_paid
),
held as (
 select h.report_id,h.product_code,'D:OPEN:HELD:'||h.report_id pool_key,'D:HELD:'||h.batch_id scope_key,h.reported_qty-h.received_qty qty,
  round(sum(a.line_value)*(h.reported_qty-h.received_qty)/h.reported_qty,6) value_usd
 from public.bb_batch_damage_reports h left join public.stock_activity a on a.movement_id=h.movement_id and a.product_code=h.product_code and a.movement_type='BATCH_DAMAGE_REPORT'
 where h.reported_qty>h.received_qty group by h.report_id,h.product_code,h.batch_id,h.reported_qty,h.received_qty
),
issued as (
 select a.transaction_id,a.product_code,a.qty,a.line_value,sy.invoice_id,i.line_id,i.qty invoice_qty,
 a.from_bucket in ('WAREHOUSE_ZERO_COST','BATCH_ZERO_COST') free_source,
 count(*) over(partition by sy.invoice_id,i.line_id,a.product_code,a.from_bucket in ('WAREHOUSE_ZERO_COST','BATCH_ZERO_COST')) parts
 from public.stock_activity a left join public.sales_stock_sync sy on sy.stock_movement_id=a.movement_id
 left join public.invoice_lines i on i.invoice_id=sy.invoice_id and i.line_id=split_part(a.client_request_id,':',2)
 where a.movement_type in ('DIRECT_SALE','BATCH_SALE') and a.to_bucket='EXTERNAL' and a.from_bucket in ('WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST','BATCH_PENDING','BATCH_ZERO_COST')
),
returned as (
 select sr.invoice_id,sr.line_id,a.product_code,a.to_bucket in ('WAREHOUSE_ZERO_COST','BATCH_ZERO_COST') free_source,sum(a.qty) qty,sum(a.line_value) value,
 bool_or(a.line_value is null or a.line_value<0 or a.qty<=0) invalid
 from public.stock_activity a left join public.sales_returns sr on sr.return_id=a.reference_no
 where a.movement_type in ('DIRECT_SALE_RETURN','BATCH_SALE_RETURN','POSTCLOSE_SALE_RETURN') group by 1,2,3,4
),
sale_basis as (
 select i.*,i.qty-coalesce(r.qty,0) remaining_qty,i.line_value-coalesce(r.value,0) remaining_value_usd,r.invalid
 from issued i left join returned r using(invoice_id,line_id,product_code,free_source)
),
financial as (select invoice_id,line_id,sum(qty) qty from public.sales_returns group by 1,2),
obligations as (
 select 'BORROW'::text kind,i.borrow_id source_ref,i.product_code,round(i.borrowed_qty*i.cost_basis_snapshot,2) original_value_usd,
 round(round(i.borrowed_qty*i.cost_basis_snapshot,2)*i.cleared_qty/i.borrowed_qty,6) settled_basis_usd,'legacy-loan-register'::text evidence_ref
 from public.stock_customer_borrow_items i where i.borrowed_qty>i.cleared_qty
 union all
 select 'EXCHANGE',i.clearance_transaction_id,i.product_code,i.exchange_value,coalesce((select sum(s.line_value) from public.stock_activity s where s.source_id=i.exchange_item_id::text and s.movement_type='DAMAGE_EXCHANGE_RECEIVE'),0),'legacy-exchange-receipts'
 from public.stock_damage_exchange_items i where i.exchange_qty>i.received_qty and i.status in ('PENDING','PARTIAL')
 union all
 select 'RECOVERY',i.clearance_transaction_id,i.product_code,i.recovery_value,i.recovered_amount_usd,'legacy-recovery-register'
 from public.stock_damage_recovery_items i where i.recovery_value>i.recovered_amount_usd
 union all
 select 'WRITEOFF',a.transaction_id,a.product_code,round(coalesce(a.line_value,a.qty*a.unit_cost),2),0,'legacy-unposted-writeoff'
 from public.stock_activity a where a.movement_type='DAMAGE_CLEAR' and a.damage_clearance_type='DEDUCT_AS_COST' and not exists(select from public.stock_damage_inventory_writeoffs w where w.clearance_transaction_id=a.transaction_id)
),
pools as (select * from good_pools union all select * from damage_pools union all select product_code,pool_key,qty,value_usd from held),
lots as (select * from good_lots union all select product_code,pool_key,scope_key,expiry_date,qty from damage_remaining union all select product_code,pool_key,scope_key,null::date,qty from held),
qty_drift as (
 select r.product_code,r.total_good legacy_qty,coalesce(g.qty,0) operational_qty,r.total_value preserved_value
 from register r left join good_pools g using(product_code) where r.total_good<>coalesce(g.qty,0)
),
checks as (
 select 'NEGATIVE_OR_UNKNOWN_SCOPE' reason,count(*) n from scope_qty s left join register r using(product_code) where s.qty<0 or s.scope_key is null or r.product_code is null
 union all select 'INVALID_POOL',count(*) from pools where qty<=0 or value_usd is null or value_usd<0
 union all select 'UNREPRESENTED_REGISTER_VALUE',count(*) from register r left join good_pools g using(product_code) where r.total_value<>coalesce(g.value_usd,0)
 union all select 'DAMAGE_QUANTITY_MISMATCH',count(*) from register r full join (select product_code,sum(qty) qty from damage_remaining group by 1) d using(product_code) where coalesce(r.damaged,0)<>coalesce(d.qty,0)
 union all select 'INVALID_DAMAGE_LOCATION',count(*) from damage_remaining d where not exists(select from public.locations l where 'D:'||l.location_code=d.scope_key)
 union all select 'SALE_BASIS_INVALID',count(*) from sale_basis where line_id is null or parts<>1 or qty<=0 or line_value is null or line_value<0 or remaining_qty<0 or remaining_value_usd<0 or (remaining_qty=0 and remaining_value_usd<>0) or invalid
 union all select 'UNMATCHED_RETURN',count(*) from returned r where not exists(select from issued i where i.invoice_id=r.invoice_id and i.line_id=r.line_id and i.product_code=r.product_code and i.free_source=r.free_source)
 union all select 'SALE_FINANCIAL_QTY',count(*) from (select i.invoice_id,i.line_id from sale_basis i left join financial f using(invoice_id,line_id) group by i.invoice_id,i.line_id,i.invoice_qty,f.qty having sum(i.qty) is distinct from i.invoice_qty or sum(i.remaining_qty) is distinct from i.invoice_qty-coalesce(f.qty,0)) bad
 union all select 'OBLIGATION_BASIS',count(*) from obligations where original_value_usd is null or original_value_usd<0 or settled_basis_usd is null or settled_basis_usd<0 or settled_basis_usd>original_value_usd
 union all select 'LOT_POOL_MISMATCH',count(*) from pools p full join (select product_code,pool_key,sum(qty) qty from lots group by 1,2) l using(product_code,pool_key) where p.qty is distinct from l.qty
),
document as (
 select jsonb_build_object(
 'observedAt',now(),'warehouse',(select warehouse from cfg),'maxActivityDate',(select max(activity_date) from public.stock_activity),
 'basis','RECORDED_REGISTER_DRAFT_REQUIRES_CUTOVER_APPROVAL',
 'pools',coalesce((select jsonb_agg(to_jsonb(p) order by product_code,pool_key) from pools p),'[]'),
 'lots',coalesce((select jsonb_agg(to_jsonb(l) order by product_code,pool_key,scope_key,expiry_date) from lots l),'[]'),
 'legacy',coalesce((select jsonb_agg(jsonb_build_object('original_sale_id','legacy:'||transaction_id,'product_code',product_code,'remaining_qty',remaining_qty,'remaining_value_usd',remaining_value_usd,'source_ref',invoice_id) order by transaction_id) from sale_basis where remaining_qty>0),'[]'),
 'obligations',coalesce((select jsonb_agg(to_jsonb(o) order by kind,source_ref,product_code) from obligations o),'[]'),
 'damage',coalesce((select jsonb_agg(jsonb_build_object('source_transaction',transaction_id,'scope_key',scope_key,'pool_key',pool_key,'expiry_date',expiry_date,'qty',qty,'evidence_ref','legacy-damage-receipt-register') order by transaction_id) from damage_remaining),'[]'),
 'held',coalesce((select jsonb_agg(jsonb_build_object('report_id',report_id,'pool_key',pool_key,'evidence_ref','legacy-held-damage-register') order by report_id) from held),'[]'),
 'quantityDrift',coalesce((select jsonb_agg(to_jsonb(q) order by product_code) from qty_drift q),'[]'),
 'expiryEvidence',coalesce((select jsonb_agg(to_jsonb(n) order by scope_key,product_code,expiry_date) from net n where qty<>0),'[]'),
 'blockingChecks',coalesce((select jsonb_object_agg(reason,n) from checks where n>0),'{}')
 ) draft
)
-- SUMMARY PROJECTION (replace only this select with select draft from document
-- to retrieve the complete reviewed JSON inside a consistent snapshot).
select jsonb_build_object(
 'observedAt',draft->'observedAt','maxActivityDate',draft->'maxActivityDate','warehouse',draft->'warehouse',
 'goodQty',(select sum(qty) from good_pools),'goodUSD',(select sum(value_usd) from good_pools),
 'damageQty',(select sum(qty) from damage_pools),'damageUSD',(select sum(value_usd) from damage_pools),
 'heldQty',(select coalesce(sum(qty),0) from held),'heldUSD',(select coalesce(sum(value_usd),0) from held),
 'lotCount',jsonb_array_length(draft->'lots'),'knownGoodQty',(select sum(qty) from good_lots where expiry_date is not null),
 'unknownGoodQty',(select sum(qty) from good_lots where expiry_date is null),
 'legacyBasisCount',jsonb_array_length(draft->'legacy'),'obligationCount',jsonb_array_length(draft->'obligations'),
 'quantityDrift',draft->'quantityDrift','blockingChecks',draft->'blockingChecks'
) preview from document;
rollback;
