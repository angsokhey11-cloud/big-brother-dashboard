\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.locations(location_code,location_name,active) values('P','Fixture',true);
insert into public.staff(staff_id,staff_name,status) values('IE-ST','Fixture','active');
insert into public.app_users(user_id,staff_id,active,email) values(auth.uid(),'IE-ST',true,'fixture@example.invalid');
insert into public.customers(customer_id,customer_name,active,location_code) values('IE-C','Fixture Customer',true,'P');
insert into public.products(product_code,product_name,unit,active,track_stock,item_type) values
 ('IE-A','A','pcs',true,true,'PRODUCT'),('IE-B','B','pcs',true,true,'PRODUCT');
insert into public.invoices(invoice_id,invoice_no,invoice_date,customer_id,customer_name_snapshot,currency,grand_total,batch_id,location_code,payment_method,subtotal,amount_paid,outstanding,reversal_amount)
values('IE1','INV-IE1',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-C','Fixture Customer','USD',40,null,'P','Credit',40,0,40,0),
 ('IE2','INV-IE2',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-C','Fixture Customer','USD',20,'IE-BATCH','P','Credit',20,0,20,0);
update public.invoices set exchange_rate=1,discount=0 where invoice_id in ('IE1','IE2');
insert into public.stock_batches(batch_id,batch_date,location_code,status,issued_qty,sold_qty) values('IE-BATCH',current_date,'P','Open',5,2);
insert into public.stock_batch_items(batch_id,product_code,issued_qty,sold_qty_snapshot,pending_qty_snapshot,purchased_issued_qty,purchased_sold_qty_snapshot,purchased_pending_qty_snapshot,zero_cost_pending_qty_snapshot,zero_cost_sold_qty_snapshot)
 values('IE-BATCH','IE-B',5,2,3,5,2,3,0,0);
insert into public.sales_stock_sync(invoice_id,stock_movement_id) values('IE1','IE-M1'),('IE2','IE-M2');
insert into public.invoice_lines(line_id,invoice_id,line_no,entry_type,product_code,display_product_code,product_name_snapshot,qty,unit_price,line_total,stock_allocation_json)
values('IE-L1','IE1',1,'EXACT','IE-A','IE-A','A',4,10,40,'[{"source":"PURCHASED","qty":4}]'),
 ('IE-L2','IE2',1,'EXACT','IE-B','IE-B','B',2,10,20,'[{"productCode":"IE-B","source":"PURCHASED","qty":2}]');
-- Technical opening quantities are seeded while disabled; canonical pool
-- and expiry state are independently seeded before active sales.
insert into public.stock_activity(transaction_id,movement_id,activity_date,product_code,qty,location_code,from_bucket,to_bucket,to_location_code,movement_type)
values('TRX-000001','STK-000001',current_date,'IE-A',10,'P','EXTERNAL','WAREHOUSE_GOOD','P','PURCHASE'),
 ('TRX-000002','STK-000002',current_date,'IE-B',5,'P','EXTERNAL','BATCH_PENDING','P','BATCH_STOCK');
set constraints all immediate;
set constraints all deferred;
insert into bb_inventory_v2.pool values('IE-A','GOOD',10,20),('IE-B','GOOD',5,10);
insert into bb_inventory_v2.lot values('IE-A','GOOD','W:P','2029-01-01',10),('IE-B','GOOD','B:IE-BATCH','2029-01-01',5);
update bb_inventory_v2.control set cutover=date_trunc('month',now() at time zone 'Asia/Phnom_Penh')::date,snapshot_ref='INVOICE_EDIT',enabled=true;
insert into public.stock_activity(transaction_id,movement_id,activity_date,product_code,qty,location_code,from_bucket,to_bucket,from_location_code,movement_type,client_request_id,batch_id)
values('TRX-000003','IE-M1',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-A',4,'P','WAREHOUSE_GOOD','EXTERNAL','P','DIRECT_SALE','INVOICE:IE-L1',null),
 ('TRX-000004','IE-M2',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-B',2,'P','BATCH_PENDING','EXTERNAL','P','BATCH_SALE','BATCH-INVOICE:IE-L2','IE-BATCH');
insert into public.stock_activity(transaction_id,movement_id,activity_date,product_code,qty,location_code,from_bucket,to_bucket,to_location_code,movement_type,purchase_item_id,expiry_date,line_value)
 values('TRX-000005','STK-000003',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-A',4,'P','EXTERNAL','WAREHOUSE_GOOD','P','PURCHASE','IE-PURCHASE','2029-01-02',16);
set constraints all immediate;
set constraints all deferred;
-- The real insert triggers must not double-post new correction lines.
create trigger fixture_stock_insert after insert on public.invoice_lines for each row execute function public.bb_stock_invoice_line_after_insert();
create trigger fixture_stock_insert_source after insert on public.invoice_lines for each row execute function public.bb_stock_invoice_line_source_aware_after_insert();
do $$
declare p jsonb; d jsonb; before_events integer;
begin
 p:='{"invoiceId":"IE1","invoiceNo":"INV-IE1","customerId":"IE-C","paymentMethod":"Credit","locationCode":"P","items":[{"lineId":"IE-L1","qty":2,"unitPrice":10}]}';
 d:=public.bb_sales_history_update_invoice_core_access_v1(p);
 if d->>'success'<>'true' or (select qty from public.invoice_lines where line_id='IE-L1')<>2
  or (select qty from public.stock_activity where transaction_id='TRX-000003')<>4
  or (select qty from bb_inventory_v2.pool where product_code='IE-A' and pool_key='GOOD')<>12
  or (select value_usd from bb_inventory_v2.pool where product_code='IE-A' and pool_key='GOOD')<>32
 then raise exception 'Actual invoice reduction failed: %',d;end if;
 p:=jsonb_set(p,'{items,0,qty}','5');
 d:=public.bb_sales_history_update_invoice_core_access_v1(p);
 if (select qty from bb_inventory_v2.pool where product_code='IE-A' and pool_key='GOOD')<>9
 or (select value_usd from bb_inventory_v2.pool where product_code='IE-A' and pool_key='GOOD')<>24
 or (select sum(cogs_usd) from bb_inventory_v2.event where product_code='IE-A')<>12
 or (select sum(qty) from bb_inventory_v2.active_sale_rows('IE-M1'))<>5 then raise exception 'Actual invoice increase/active source failed: %',d;end if;
 select count(*) into before_events from bb_inventory_v2.event;
 perform public.bb_sales_history_update_invoice_core_access_v1(p);
 if (select count(*) from bb_inventory_v2.event)<>before_events then raise exception 'Identical edit double posted';end if;
 p:=jsonb_set(p,'{items,0,unitPrice}','12');
 perform public.bb_sales_history_update_invoice_core_access_v1(p);
 if (select count(*) from bb_inventory_v2.event)<>before_events then raise exception 'Price-only edit posted stock';end if;
 begin
  perform public.bb_sales_history_update_invoice_core_access_v1(jsonb_set(p,'{items,0,qty}','100'));
  raise exception 'Insufficient inventory accepted';
 exception when others then if sqlerrm not like 'Insufficient%' then raise;end if;end;
 if (select qty from public.invoice_lines where line_id='IE-L1')<>5 then raise exception 'Failed invoice edit changed financial line';end if;
 -- Replace original line by a new exact line. Restored cost is original
 -- event cost; the newly issued stock uses the newly calculated average.
 p:=jsonb_set(p,'{items}','[{"productCode":"IE-A","qty":2,"unitPrice":11}]');
 perform public.bb_sales_history_update_invoice_core_access_v1(p);
 if exists(select 1 from public.invoice_lines where line_id='IE-L1') or (select sum(qty) from bb_inventory_v2.active_sale_rows('IE-M1'))<>2
 or (select count(*) from bb_inventory_v2.invoice_edit_insert_context)<>0 then raise exception 'New correction line or active source failed';end if;
 p:='{"invoiceId":"IE2","invoiceNo":"INV-IE2","customerId":"IE-C","paymentMethod":"Credit","locationCode":"P","items":[{"lineId":"IE-L2","qty":1,"unitPrice":10}]}';
 perform public.bb_sales_history_update_invoice_core_access_v1(p);
 if not exists(select 1 from public.stock_batch_items where batch_id='IE-BATCH' and pending_qty_snapshot=4 and sold_qty_snapshot=1 and purchased_pending_qty_snapshot=4 and purchased_sold_qty_snapshot=1)
 then raise exception 'Batch reduction counters wrong';end if;
 perform public.bb_sales_history_update_invoice_core_access_v1(jsonb_set(p,'{items,0,qty}','3'));
 if not exists(select 1 from public.stock_batch_items where batch_id='IE-BATCH' and pending_qty_snapshot=2 and sold_qty_snapshot=3 and purchased_pending_qty_snapshot=2 and purchased_sold_qty_snapshot=3)
 then raise exception 'Batch increase counters wrong';end if;
end $$;
set constraints all immediate;
rollback;
