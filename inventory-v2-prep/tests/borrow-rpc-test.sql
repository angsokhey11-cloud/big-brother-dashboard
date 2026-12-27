\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.locations values('P','Fixture Warehouse',true);
insert into public.staff values('STAFF-FIXTURE','Fixture staff','active');
insert into public.products values('A','A','unit',true,true,'PRODUCT'),('C','C','unit',true,true,'PRODUCT');
insert into public.customers values('CUSTOMER','Fixture customer',true);
insert into public.stock_batches(batch_id,location_code,status,salesman_staff_id,salesman_name_snapshot,location_name_snapshot) values('B1','P','OPEN','SALE1','Salesman','Fixture Warehouse'),('B2','P','OPEN','SALE2','Different Salesman','Fixture Warehouse');
select bb_inventory_v2.seed_opening('2026-12-01','BORROW_RPC_FIXTURE','[{"product_code":"A","pool_key":"GOOD","qty":10,"value_usd":20}]',
 '[{"product_code":"A","pool_key":"GOOD","scope_key":"W:P","expiry_date":"2027-01-01","qty":10}]');
update bb_inventory_v2.control set enabled=true;
do $$
declare p jsonb:='{"movementType":"CUSTOMER_BORROW","requestId":"BOR-REQ1","batchId":"B1","customerId":"CUSTOMER","activityDate":"2026-12-01","items":[{"productCode":"A","qty":4,"expiryParts":[{"qty":2,"expiryDate":"2027-02-01"},{"qty":2,"expiryDate":"2027-03-01"}]}]}';j jsonb;bid text;req jsonb;
begin
 begin
  perform public.bb_stock_save_customer_borrow(p-'requestId');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%requires request ID%' then raise;end if;end;
 j:=public.bb_flow_save(p);bid:=j->>'borrowId';
 if (j->>'inventoryCarryingValueUsd')::numeric<>8 or (select value_usd/qty from bb_inventory_v2.pool where product_code='A' and pool_key='GOOD')<>2 then raise exception 'Borrow changed weighted average %',j;end if;
 if (select sum(remaining_qty) from bb_inventory_v2.open_obligations where kind='BORROW')<>4 or (select sum(remaining_value_usd) from bb_inventory_v2.open_obligations where kind='BORROW')<>8 then raise exception 'Missing borrow obligation';end if;
 if (public.bb_flow_save(p)->>'duplicate')::boolean is not true then raise exception 'Borrow retry not idempotent';end if;
 begin
  perform public.bb_flow_save(p||'{"requestId":"BOR-NOCOST","items":[{"productCode":"C","qty":1,"expiryDate":"2027-02-01"}]}');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%No current unified inventory average%' then raise;end if;end;
 -- A real later purchase changes the average, but never the original obligation.
 perform bb_inventory_v2.post('borrow-test-purchase','PURCHASE_RECEIPT','A','2026-12-02',auth.uid()::text,'fixture purchase',6,null,'W:P',null,'2027-04-01',24);
 if public.bb_stock_borrow_cost_basis_internal('A')<>2.6 then raise exception 'Current borrow average read mismatch';end if;
 req:=jsonb_build_object('movementType','CUSTOMER_BORROW_CLEAR','requestId','BCL-REQ1','borrowId',bid,'batchId','B1','activityDate','2026-12-03','items',jsonb_build_array(jsonb_build_object('productCode','A','qty',3,'expiryParts',jsonb_build_array(jsonb_build_object('qty',2,'expiryDate','2027-02-01'),jsonb_build_object('qty',1,'expiryDate','2027-03-01')))));
 begin
  perform public.bb_flow_save(req||'{"batchId":"B2"}');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%belongs to salesman%' then raise;end if;end;
 j:=public.bb_flow_save(req);
 if (j->>'inventoryCarryingValueUsd')::numeric<>7.8 or (j->>'obligationBasisUsd')::numeric<>6 or (j->>'settlementDifferenceUsd')::numeric<>1.8 then raise exception 'Borrow return variance mismatch %',j;end if;
 if (select remaining_qty from bb_inventory_v2.open_obligations where kind='BORROW' and remaining_qty>0)<>1 then raise exception 'Borrow remaining quantity';end if;
 if (public.bb_flow_save(req)->>'duplicate')::boolean is not true then raise exception 'Borrow return retry not idempotent';end if;
 req:=req||'{"requestId":"BCL-REQ2","items":[{"productCode":"A","qty":1,"expiryDate":"2027-03-01"}]}';
 j:=public.bb_flow_save(req);
 if (j->>'inventoryCarryingValueUsd')::numeric<>2.6 or (j->>'obligationBasisUsd')::numeric<>2 or (j->>'settlementDifferenceUsd')::numeric<>0.6 then raise exception 'Final borrow return variance mismatch';end if;
 if (select status from public.stock_customer_borrows where borrow_id=bid)<>'CLEARED' or (select sum(remaining_qty) from bb_inventory_v2.open_obligations where kind='BORROW')<>0 or (select pending_qty_snapshot from public.stock_batch_items where batch_id='B1' and product_code='A')<>0 then raise exception 'Borrow did not settle atomically';end if;
 if (select sum(qty) from public.bb_flow_expiry where request_id='BOR-REQ1')<>4 or (select sum(qty) from public.bb_flow_expiry where request_id like 'BCL-REQ%')<>4 then raise exception 'Borrow expiry compatibility missing';end if;
 if (select sum(cogs_usd) from bb_inventory_v2.event)<>0 or (select count(*) from public.expenses)<>0 then raise exception 'Borrow created sale COGS or expense';end if;
end $$;
set constraints all immediate;
select bb_inventory_v2.assert_balanced();
rollback;
