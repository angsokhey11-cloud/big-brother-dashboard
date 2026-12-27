\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update bb_inventory_v2.control set cutover='2027-01-01',snapshot_ref='CANCEL_FIXTURE',enabled=true;
insert into public.sales_stock_sync values('IC','IC-MOVE');
insert into public.invoice_lines(line_id,invoice_id) values('IC-LINE','IC');
select bb_inventory_v2.post('IC-OPEN','PURCHASE_RECEIPT','IC-SKU','2027-01-01',auth.uid()::text,'purchase',5,null,'W:P',null,'2027-04-01',10);
insert into public.stock_activity(transaction_id,movement_id,movement_type,activity_date,product_code,qty,location_code,from_bucket,to_bucket,from_location_code,client_request_id)
values('IC-OUT','IC-MOVE','DIRECT_SALE','2027-01-02','IC-SKU',3,'P','WAREHOUSE_GOOD','EXTERNAL','P','INVOICE:IC-LINE:original');
set constraints all immediate;
set constraints all deferred;
insert into public.stock_activity(transaction_id,movement_id,movement_type,activity_date,product_code,qty,location_code,from_bucket,to_bucket,to_location_code,client_request_id,reference_no)
values('IC-IN','IC-CANCEL','INVOICE_CANCELLATION','2027-01-02','IC-SKU',3,'P','EXTERNAL','WAREHOUSE_GOOD','P','INVOICE-CANCEL:IC:IC-OUT','IC');
update public.stock_activity set movement_type='CANCELLED_SALE' where transaction_id='IC-OUT';
select bb_inventory_v2.flush_invoice_cancellation('IC','IC-CANCEL');
delete from public.invoice_lines where invoice_id='IC';
delete from public.sales_stock_sync where invoice_id='IC';
set constraints all immediate;
do $$begin
 if (select sum(cogs_usd) from bb_inventory_v2.event where product_code='IC-SKU')<>0
 or (select qty from bb_inventory_v2.pool where product_code='IC-SKU' and pool_key='GOOD')<>5
 or (select value_usd from bb_inventory_v2.pool where product_code='IC-SKU' and pool_key='GOOD')<>10
 or (select count(*) from bb_inventory_v2.event where kind='SALE_REVERSAL')<>1
 then raise exception 'Cancellation before active invoice archival failed';end if;
end$$;
rollback;
