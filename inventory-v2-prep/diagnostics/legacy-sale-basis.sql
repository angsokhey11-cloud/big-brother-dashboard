-- Read-only reconciliation. Keep the original booked amount and rounded
-- unit-price extension separate. Neither constitutes approval for seeding.
with issued as (
 select a.transaction_id,a.product_code,a.activity_date,a.qty,a.unit_cost,a.line_value,
 a.from_bucket in ('WAREHOUSE_ZERO_COST','BATCH_ZERO_COST') free_source,
 split_part(a.client_request_id,':',2) line_id,sy.invoice_id,i.qty invoice_qty,
 count(*) over(partition by sy.invoice_id,split_part(a.client_request_id,':',2),a.product_code,
 a.from_bucket in ('WAREHOUSE_ZERO_COST','BATCH_ZERO_COST')) parts
 from public.stock_activity a left join public.sales_stock_sync sy on sy.stock_movement_id=a.movement_id
 left join public.invoice_lines i on i.invoice_id=sy.invoice_id and i.line_id=split_part(a.client_request_id,':',2)
 where a.movement_type in ('DIRECT_SALE','BATCH_SALE') and a.to_bucket='EXTERNAL'
 and a.from_bucket in ('WAREHOUSE_ZERO_COST','BATCH_ZERO_COST','BATCH_PENDING','WAREHOUSE_GOOD')
), returned as (
 select sr.invoice_id,sr.line_id,a.product_code,a.to_bucket in ('WAREHOUSE_ZERO_COST','BATCH_ZERO_COST') free_source,
 sum(a.qty) returned_qty,sum(a.line_value) return_value,count(*) filter(where a.line_value is null) missing_values
 from public.sales_returns sr join public.stock_activity a on a.reference_no=sr.return_id
 where a.movement_type in ('DIRECT_SALE_RETURN','BATCH_SALE_RETURN','POSTCLOSE_SALE_RETURN')
 group by 1,2,3,4
), financial as (
 select invoice_id,line_id,sum(qty) qty from public.sales_returns group by 1,2
), checks as (
 select i.*,r.returned_qty,r.return_value,r.missing_values,
 sum(i.qty-coalesce(r.returned_qty,0)) over(partition by i.invoice_id,i.line_id) physical_remaining,
 i.invoice_qty-coalesce(f.qty,0) financial_remaining
 from issued i left join returned r using(invoice_id,line_id,product_code,free_source)
 left join financial f using(invoice_id,line_id)
), review as (
 select *,case
 when invoice_qty is null or parts<>1 or physical_remaining<>financial_remaining or returned_qty>qty then 'LINK_OR_QTY'
 when line_value is null or line_value<0 or missing_values>0 or return_value<0 or return_value>line_value then 'VALUE'
 when not free_source and line_value=0 then 'ZERO_ON_PAID'
 when free_source and line_value<>0 then 'NONZERO_ON_FREE'
 when returned_qty>0 then 'RETURN_HISTORY'
 when round(unit_cost*qty,2) is distinct from line_value then 'EXTENSION_DIFF'
 else 'MATCH' end reason
 from checks
)
select reason,count(*) issue_rows,sum(qty) issued_qty,sum(coalesce(returned_qty,0)) returned_qty,
 sum(line_value) booked_usd,sum(round(unit_cost*qty,2)) extended_usd,
 max(abs(line_value-round(unit_cost*qty,2))) max_difference_usd
from review group by reason order by reason;
