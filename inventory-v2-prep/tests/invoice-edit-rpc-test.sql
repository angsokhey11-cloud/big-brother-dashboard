\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.locations(location_code,location_name,active) values('P','Fixture',true);
insert into public.staff(staff_id,staff_name,status) values('IE-ST','Fixture','active');
insert into public.app_users(user_id,staff_id,active,email) values(auth.uid(),'IE-ST',true,'fixture@example.invalid');
insert into public.customers(customer_id,customer_name,active,location_code) values('IE-C','Fixture Customer',true,'P');
insert into public.products(product_code,product_name,unit,active,track_stock,item_type) values
 ('IE-A','A','pcs',true,true,'PRODUCT'),('IE-B','B','pcs',true,true,'PRODUCT'),('IE-C-SKU','C','pcs',true,true,'PRODUCT'),('IE-GA','GA','pcs',true,true,'PRODUCT'),('IE-GB','GB','pcs',true,true,'PRODUCT');
insert into public.product_group_mapping values('IE-GA','IE-GROUP',true,'active'),('IE-GB','IE-GROUP',true,'active');
insert into public.invoices(invoice_id,invoice_no,invoice_date,customer_id,customer_name_snapshot,currency,grand_total,batch_id,location_code,payment_method,subtotal,amount_paid,outstanding,reversal_amount)
values('IE1','INV-IE1',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-C','Fixture Customer','USD',40,null,'P','Credit',40,0,40,0),
 ('IE2','INV-IE2',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-C','Fixture Customer','USD',20,'IE-BATCH','P','Credit',20,0,20,0),
 ('IE3','INV-IE3',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-C','Fixture Customer','USD',30,'IE-G','P','Credit',30,0,30,0);
update public.invoices set exchange_rate=1,discount=0 where invoice_id in ('IE1','IE2','IE3');
insert into public.stock_batches(batch_id,batch_date,location_code,status,issued_qty,sold_qty) values('IE-BATCH',current_date,'P','Open',5,2),('IE-G',current_date,'P','Open',8,3);
insert into public.stock_batch_items(batch_id,product_code,issued_qty,sold_qty_snapshot,pending_qty_snapshot,purchased_issued_qty,purchased_sold_qty_snapshot,purchased_pending_qty_snapshot,zero_cost_pending_qty_snapshot,zero_cost_sold_qty_snapshot)
 values('IE-BATCH','IE-B',5,2,3,5,2,3,0,0),('IE-G','IE-GA',4,2,2,4,2,2,0,0),('IE-G','IE-GB',4,1,3,0,0,0,3,1);
update public.stock_batch_items set zero_cost_issued_qty=4 where batch_id='IE-G' and product_code='IE-GB';
insert into public.sales_stock_sync(invoice_id,stock_movement_id) values('IE1','IE-M1'),('IE2','IE-M2'),('IE3','IE-M3');
insert into public.invoice_lines(line_id,invoice_id,line_no,entry_type,product_code,display_product_code,product_name_snapshot,qty,unit_price,line_total,stock_allocation_json)
values('IE-L1','IE1',1,'EXACT','IE-A','IE-A','A',4,10,40,'[{"source":"PURCHASED","qty":4}]'),
 ('IE-L2','IE2',1,'EXACT','IE-B','IE-B','B',2,10,20,'[{"productCode":"IE-B","source":"PURCHASED","qty":2}]');
insert into public.invoice_lines(line_id,invoice_id,line_no,entry_type,product_group_code,display_product_code,product_name_snapshot,qty,unit_price,line_total,stock_allocation_json) values('IE-L3','IE3',1,'GROUP','IE-GROUP','IE-GROUP','Group',3,10,30,'[{"productCode":"IE-GA","source":"PURCHASED","qty":2},{"productCode":"IE-GB","source":"ZERO_COST","qty":1}]');
-- Technical opening quantities are seeded while disabled; canonical pool
-- and expiry state are independently seeded before active sales.
insert into public.stock_activity(transaction_id,movement_id,activity_date,product_code,qty,location_code,from_bucket,to_bucket,to_location_code,movement_type)
values('TRX-000001','STK-000001',current_date,'IE-A',10,'P','EXTERNAL','WAREHOUSE_GOOD','P','PURCHASE'),
 ('TRX-000002','STK-000002',current_date,'IE-B',5,'P','EXTERNAL','BATCH_PENDING','P','BATCH_STOCK'),
 ('TRX-000006','STK-000004',current_date,'IE-C-SKU',5,'P','EXTERNAL','WAREHOUSE_GOOD','P','PURCHASE'),
 ('TRX-000007','STK-000005',current_date,'IE-GA',4,'P','EXTERNAL','BATCH_PENDING','P','BATCH_STOCK'),('TRX-000008','STK-000006',current_date,'IE-GB',4,'P','EXTERNAL','BATCH_ZERO_COST','P','BATCH_STOCK');
set constraints all immediate;
set constraints all deferred;
insert into bb_inventory_v2.pool values('IE-A','GOOD',10,20),('IE-B','GOOD',5,10),('IE-C-SKU','GOOD',5,15),('IE-GA','GOOD',4,8),('IE-GB','GOOD',4,4);
insert into bb_inventory_v2.lot values('IE-A','GOOD','W:P','2029-01-01',10),('IE-B','GOOD','B:IE-BATCH','2029-01-01',5),('IE-C-SKU','GOOD','W:P','2029-01-01',5),('IE-GA','GOOD','B:IE-G','2029-01-01',4),('IE-GB','GOOD','B:IE-G','2029-01-02',4);
update bb_inventory_v2.control set cutover=date_trunc('month',now() at time zone 'Asia/Phnom_Penh')::date,snapshot_ref='INVOICE_EDIT',enabled=true;
insert into public.stock_activity(transaction_id,movement_id,activity_date,product_code,qty,location_code,from_bucket,to_bucket,from_location_code,movement_type,client_request_id,batch_id)
values('TRX-000003','IE-M1',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-A',4,'P','WAREHOUSE_GOOD','EXTERNAL','P','DIRECT_SALE','INVOICE:IE-L1',null),
 ('TRX-000004','IE-M2',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-B',2,'P','BATCH_PENDING','EXTERNAL','P','BATCH_SALE','BATCH-INVOICE:IE-L2','IE-BATCH'),
 ('TRX-000009','IE-M3',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-GA',2,'P','BATCH_PENDING','EXTERNAL','P','BATCH_SALE','BATCH-INVOICE:IE-L3:A','IE-G'),
 ('TRX-000010','IE-M3',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-GB',1,'P','BATCH_ZERO_COST','EXTERNAL','P','BATCH_SALE','BATCH-INVOICE:IE-L3:B','IE-G');
insert into public.stock_activity(transaction_id,movement_id,activity_date,product_code,qty,location_code,from_bucket,to_bucket,to_location_code,movement_type,purchase_item_id,expiry_date,line_value)
 values('TRX-000005','STK-000003',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-A',4,'P','EXTERNAL','WAREHOUSE_GOOD','P','PURCHASE','IE-PURCHASE','2029-01-02',16);
set constraints all immediate;
set constraints all deferred;
-- The real insert triggers must not double-post new correction lines.
create trigger fixture_stock_insert after insert on public.invoice_lines for each row execute function public.bb_stock_invoice_line_after_insert();
create trigger fixture_stock_insert_source after insert on public.invoice_lines for each row execute function public.bb_stock_invoice_line_source_aware_after_insert();
do $$
declare p jsonb; d jsonb; before_events integer; lid text; a public.stock_activity%rowtype;
begin
 p:='{"invoiceId":"IE1","invoiceNo":"INV-IE1","customerId":"IE-C","paymentMethod":"Credit","locationCode":"P","items":[{"lineId":"IE-L1","qty":2,"unitPrice":10}]}';
 d:=public.bb_sales_history_update_invoice(p);
 if d->>'success'<>'true' or (select qty from public.invoice_lines where line_id='IE-L1')<>2
  or (select qty from public.stock_activity where transaction_id='TRX-000003')<>4
  or (select qty from bb_inventory_v2.pool where product_code='IE-A' and pool_key='GOOD')<>12
  or (select value_usd from bb_inventory_v2.pool where product_code='IE-A' and pool_key='GOOD')<>32
 then raise exception 'Actual invoice reduction failed: %',d;end if;
 -- Real public wrapper must not allow a registered transaction to be
 -- relabelled without the existing guarded wallet selection.
 insert into public.bb_verified_bank_transactions(transaction_id) values('IE-REGISTERED');
 select count(*) into before_events from bb_inventory_v2.event;
 begin
  perform public.bb_sales_history_update_invoice(p||jsonb_build_object('paymentMethod','Bank','bankPayment','ABA','bankReference','IE-REGISTERED','transactionId','IE-REGISTERED'));
  raise exception 'Registered transaction without allocation accepted';
 exception when others then
  if sqlerrm<>'Use Registered Bank Balance in Invoice History to debit the selected receipt safely' then raise;end if;
 end;
 -- Same total, changed quantity: core posts a stock delta before the
 -- outer wrapper validates cash and bank. The error must roll it all back.
 begin
  perform public.bb_sales_history_update_invoice(jsonb_set(jsonb_set(p,'{items,0,qty}','4'),'{items,0,unitPrice}','5')||
   jsonb_build_object('paymentMethod','Cash + Bank','bankPayment','ABA','bankReference','IE-MANUAL','splitCashAmount',1,'splitBankAmount',1));
  raise exception 'Invalid split accepted';
 exception when others then
  if sqlerrm<>'Cash Amount + Bank Amount must equal Grand Total' then raise;end if;
 end;
 if (select qty from public.invoice_lines where line_id='IE-L1')<>2
 or (select payment_method from public.invoices where invoice_id='IE1')<>'Credit'
 or (select count(*) from bb_inventory_v2.event)<>before_events
 or (select value_usd from bb_inventory_v2.pool where product_code='IE-A' and pool_key='GOOD')<>32
 or exists(select from public.payments where invoice_id='IE1')
 then raise exception 'Wrapper error did not roll back the full correction';end if;
 -- Valid split with the same quantity correction and same grand total.
 -- Deliberately roll back this test case to keep the original fixture.
 begin
  d:=public.bb_sales_history_update_invoice(jsonb_set(jsonb_set(p,'{items,0,qty}','4'),'{items,0,unitPrice}','5')||
   jsonb_build_object('paymentMethod','Cash + Bank','bankPayment','ABA','bankReference','IE-MANUAL','splitCashAmount',10,'splitBankAmount',10));
  if (select qty from public.invoice_lines where line_id='IE-L1')<>4
   or (select outstanding from public.invoices where invoice_id='IE1')<>0
   or (select count(*) from public.payments where invoice_id='IE1')<>2
   or (select sum(amount) from public.payments where invoice_id='IE1')<>20
   then raise exception 'Valid split correction failed: %',d;end if;
  raise exception 'WRAPPER_SUCCESS_ROLLBACK';
 exception when others then
  if sqlerrm<>'WRAPPER_SUCCESS_ROLLBACK' then raise;end if;
 end;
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
 begin
  perform public.bb_sales_history_update_invoice_core_access_v1(jsonb_set(p,'{items,0,qty}','5.00001'));
  raise exception 'Excess precision accepted';
 exception when others then if sqlerrm<>'Invoice correction quantity exceeds legacy posting precision' then raise;end if;end;

 -- Replace original line by a new exact line. Restored cost is original
 -- event cost; the newly issued stock uses the newly calculated average.
 p:=jsonb_set(p,'{items}','[{"lineId":"IE-L1","productCode":"IE-C-SKU","qty":2,"unitPrice":11}]');
 perform public.bb_sales_history_update_invoice_core_access_v1(p);
 if exists(select 1 from public.invoice_lines where line_id='IE-L1') or (select sum(qty) from bb_inventory_v2.active_sale_rows('IE-M1'))<>2
 or (select count(*) from bb_inventory_v2.invoice_edit_insert_context)<>0
 or (select qty from bb_inventory_v2.pool where product_code='IE-C-SKU' and pool_key='GOOD')<>3
 or (select qty from bb_inventory_v2.pool where product_code='IE-A' and pool_key='GOOD')<>14
 then raise exception 'New correction line or active source failed';end if;
 select line_id into strict lid from public.invoice_lines where invoice_id='IE1';
 if (select remaining_purchased_qty from public.bb_invoice_reversal_direct_source_balance_v2_internal(lid))<>2 then raise exception 'Corrected direct reversal source mismatch';end if;
 -- A later actual legacy return row resolves the new original sale even
 -- after the original line was replaced.
 insert into public.sales_returns(return_id,invoice_id,line_id,return_date,qty,stock_allocation_json)
 values('IE-RETURN','IE1',lid,(now() at time zone 'Asia/Phnom_Penh')::date,1,'[{"source":"PURCHASED","qty":1}]');
 insert into public.stock_activity(transaction_id,movement_id,activity_date,product_code,qty,location_code,from_bucket,to_bucket,to_location_code,movement_type,reference_no,expiry_date)
 values(public.bb_next_prefixed_id('public.stock_activity'::regclass,'transaction_id','TRX',6),'IE-RET-M',(now() at time zone 'Asia/Phnom_Penh')::date,'IE-C-SKU',1,'P','EXTERNAL','WAREHOUSE_GOOD','P','DIRECT_SALE_RETURN','IE-RETURN','2029-01-01');
 set constraints all immediate;
 set constraints all deferred;
 if (select sum(cogs_usd) from bb_inventory_v2.event where product_code='IE-C-SKU')<>3 then raise exception 'Later reversal original cost mismatch';end if;
 p:='{"invoiceId":"IE2","invoiceNo":"INV-IE2","customerId":"IE-C","paymentMethod":"Credit","locationCode":"P","items":[{"lineId":"IE-L2","qty":1,"unitPrice":10}]}';
 perform public.bb_sales_history_update_invoice_core_access_v1(p);
 if not exists(select 1 from public.stock_batch_items where batch_id='IE-BATCH' and pending_qty_snapshot=4 and sold_qty_snapshot=1 and purchased_pending_qty_snapshot=4 and purchased_sold_qty_snapshot=1)
 then raise exception 'Batch reduction counters wrong';end if;
 perform public.bb_sales_history_update_invoice_core_access_v1(jsonb_set(p,'{items,0,qty}','3'));
 if not exists(select 1 from public.stock_batch_items where batch_id='IE-BATCH' and pending_qty_snapshot=2 and sold_qty_snapshot=3 and purchased_pending_qty_snapshot=2 and purchased_sold_qty_snapshot=3)
 then raise exception 'Batch increase counters wrong';end if;
 if (select remaining_purchased_qty from public.bb_invoice_reversal_batch_source_balance_v1_internal('IE-L2'))<>3 then raise exception 'Corrected batch reversal source mismatch';end if;
 -- A same-day cancellation uses remaining original issue fragments, not
 -- gross rows that already had correction reversals.
 for a in select * from bb_inventory_v2.active_sale_rows('IE-M2') loop
  insert into public.stock_activity(transaction_id,movement_id,activity_date,product_code,qty,location_code,from_bucket,to_bucket,to_location_code,movement_type,reference_no,client_request_id,batch_id)
  values(public.bb_next_prefixed_id('public.stock_activity'::regclass,'transaction_id','TRX',6),'IE-CANCEL-M',(now() at time zone 'Asia/Phnom_Penh')::date,a.product_code,a.qty,'P','EXTERNAL',a.from_bucket,'P','INVOICE_CANCELLATION','IE2','INVOICE-CANCEL:IE2:'||a.transaction_id,'IE-BATCH');
 end loop;
 perform bb_inventory_v2.flush_invoice_cancellation('IE2','IE-CANCEL-M');
 delete from public.invoice_lines where invoice_id='IE2';
 delete from public.sales_stock_sync where invoice_id='IE2';
 set constraints all immediate;
 if (select sum(cogs_usd) from bb_inventory_v2.event where product_code='IE-B')<>0
 or (select qty from bb_inventory_v2.pool where product_code='IE-B' and pool_key='GOOD')<>5 then raise exception 'Corrected invoice cancellation used gross rather than remaining COGS';end if;
 -- Group lines retain actual multi-SKU source allocation, including
 -- the old technical free bucket (which still carries canonical value).
 p:='{"invoiceId":"IE3","invoiceNo":"INV-IE3","customerId":"IE-C","paymentMethod":"Credit","locationCode":"P","items":[{"lineId":"IE-L3","qty":2,"unitPrice":10}]}';
 perform public.bb_sales_history_update_invoice_core_access_v1(p);
 if (select sum(qty) from bb_inventory_v2.active_sale_rows('IE-M3'))<>2 then raise exception 'Group reduction failed';end if;
 perform public.bb_sales_history_update_invoice_core_access_v1(jsonb_set(p,'{items,0,qty}','5'));
 if (select sum(qty) from bb_inventory_v2.active_sale_rows('IE-M3'))<>5
 or (select sum(pending_qty_snapshot) from public.stock_batch_items where batch_id='IE-G')<>3
 or (select sum(sold_qty_snapshot) from public.stock_batch_items where batch_id='IE-G')<>5
 then raise exception 'Group increase or technical source counters failed';end if;
 update bb_inventory_v2.control set locked_through=(now() at time zone 'Asia/Phnom_Penh')::date where singleton;
 p:=jsonb_build_object('invoiceId','IE1','invoiceNo','INV-IE1','customerId','IE-C','paymentMethod','Credit','locationCode','P',
  'items',jsonb_build_array(jsonb_build_object('lineId',lid,'qty',2,'unitPrice',99)));
 begin
  perform public.bb_sales_history_update_invoice_core_access_v1(p);
  raise exception 'Closed invoice edit accepted';
 exception when others then if sqlerrm<>'Closed historical invoice accounting is protected' then raise;end if;end;


end $$;
set constraints all immediate;
rollback;
