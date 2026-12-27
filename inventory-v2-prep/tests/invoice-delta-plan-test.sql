\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update bb_inventory_v2.control set cutover='2027-01-01',snapshot_ref='INVOICE_DELTA_TEST',enabled=true;
insert into public.sales_stock_sync values('INV-PLAN','MOVE-PLAN');
insert into public.invoice_lines(line_id,invoice_id) values('LINE-PLAN','INV-PLAN');
do $$declare e bb_inventory_v2.event%rowtype; p record; total numeric; actor text:=auth.uid()::text;
begin
 perform bb_inventory_v2.post('open','PURCHASE_RECEIPT','IP','2027-01-01',actor,'open',5,null,'W:P',null,'2027-04-01',10);
 insert into public.stock_activity(transaction_id,movement_id,movement_type,activity_date,product_code,qty,location_code,from_bucket,to_bucket,from_location_code,client_request_id)
 values('IP1','MOVE-PLAN','DIRECT_SALE','2027-01-02','IP',3,'P','WAREHOUSE_GOOD','EXTERNAL','P','INVOICE:LINE-PLAN:original');
 set constraints all immediate;
 perform bb_inventory_v2.post('new','PURCHASE_RECEIPT','IP','2027-01-03',actor,'new',2,null,'W:P',null,'2027-05-01',8);
 select sum(qty) into total from bb_inventory_v2.invoice_delta_plan('INV-PLAN','LINE-PLAN','IP','W:P',3,6,'2027-01-03') where kind='SALE';
 if total<>3 then raise exception 'Delta increase plan incorrect';end if;
 select * into strict p from bb_inventory_v2.invoice_delta_plan('INV-PLAN','LINE-PLAN','IP','W:P',3,1,'2027-01-03');
 if p.kind<>'SALE_REVERSAL' or p.qty<>2 or p.expiry_date<>'2027-04-01'::date or p.original_transaction_id<>'IP1' then raise exception 'Delta return plan incorrect';end if;
 -- Test application of canonical return at original, not current, average.
 e:=bb_inventory_v2.post('edit-return','SALE_REVERSAL','IP','2027-01-03',actor,'edit',p.qty,null,'W:P',null,p.expiry_date,null,null,p.original_sale_id);
 if e.value_usd<>4 or e.cogs_usd<>-4 then raise exception 'Delta must restore original unit cost';end if;
 select * into strict p from bb_inventory_v2.invoice_delta_plan('INV-PLAN','LINE-PLAN','IP','W:P',1,0,'2027-01-03');
 if p.qty<>1 then raise exception 'Delta ignored prior inverse';end if;
 begin
  perform bb_inventory_v2.invoice_delta_plan('INV-PLAN','LINE-PLAN','IP','W:P',3,0,'2027-01-03');
  raise exception 'Stale invoice quantity accepted';
 exception when others then if sqlerrm<>'Invoice line and immutable issued stock disagree' then raise;end if;end;
end$$;
rollback;
