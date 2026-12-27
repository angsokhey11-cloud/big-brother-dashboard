\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.locations values('P','Fixture Warehouse',true),('Q','Unassigned Warehouse',true);
insert into public.staff values('STAFF-FIXTURE','Fixture staff','active');
insert into public.products values('A','A','unit',true,true,'PRODUCT'),('B','B','unit',true,true,'PRODUCT');
insert into public.clients values('SUP','Supplier','active');
insert into public.client_products values('SUP','A',true);
insert into public.stock_damage_clearance_types values('DEDUCT_AS_COST','Deduct as Cost',true),('EXCHANGE_FOR_GOOD_PRODUCTS','Exchange',true),('CLIENT_BUY_BACK','Return to Supplier',true);
insert into public.expense_categories values('IWO','Inventory Write-Off',true);
select bb_inventory_v2.seed_opening('2026-12-01','DAMAGE_RPC_FIXTURE',
 '[{"product_code":"A","pool_key":"GOOD","qty":8,"value_usd":20},{"product_code":"B","pool_key":"GOOD","qty":2,"value_usd":0}]',
 '[{"product_code":"A","pool_key":"GOOD","scope_key":"W:P","expiry_date":"2027-01-01","qty":4},{"product_code":"A","pool_key":"GOOD","scope_key":"W:P","expiry_date":"2027-02-01","qty":4},{"product_code":"B","pool_key":"GOOD","scope_key":"W:P","expiry_date":"2027-01-01","qty":2}]');
update bb_inventory_v2.control set enabled=true;
-- Two legacy technical rows under one damage document and two canonical dates.
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,from_location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket)
 values('TRX-000001','2026-12-01','A',1,'P','P','P','STK-000001','STOCK_DAMAGE','WAREHOUSE_ZERO_COST','DAMAGED'),
 ('TRX-000002','2026-12-01','A',3,'P','P','P','STK-000001','STOCK_DAMAGE','WAREHOUSE_GOOD','DAMAGED'),
 ('TRX-000003','2026-12-01','B',2,'P','P','P','STK-000002','STOCK_DAMAGE','WAREHOUSE_ZERO_COST','DAMAGED');
insert into public.bb_flow_expiry values
 ('dmg1',1,'STK-000001','A','W:P','D:P','2027-01-01',2,auth.uid(),null),
 ('dmg1',2,'STK-000001','A','W:P','D:P','2027-02-01',2,auth.uid(),null),
 ('dmg2',1,'STK-000002','B','W:P','D:P','2027-01-01',2,auth.uid(),null);
set constraints all immediate;
set constraints all deferred;
do $$
declare p jsonb:='{"requestId":"CLEAR-1","activityDate":"2026-12-02","locationCode":"P","clearanceType":"DEDUCT_AS_COST","items":[{"productCode":"A","qty":3,"expiryParts":[{"expiryDate":"2027-01-01","qty":1},{"expiryDate":"2027-02-01","qty":2}]}]}';j jsonb;w jsonb;trx text;
begin
 j:=public.bb_stock_clear_damaged_v2(p);trx:=j->'lines'->0->>'transactionId';
 if j->>'inventoryCostVersion'<>'2' or (j->>'carryingValueUsd')::numeric<>7.5 then raise exception 'Incorrect clearance value %',j;end if;
 if (select sum(allocated_qty) from public.stock_damage_clear_allocations where clear_transaction_id=trx)<>3 then raise exception 'Missing original receipt allocation';end if;
 if (select sum(remaining_value_usd) from bb_inventory_v2.open_obligations where kind='WRITEOFF')<>7.5 then raise exception 'Missing writeoff claim';end if;
 if (public.bb_stock_clear_damaged_v2(p)->>'duplicate')::boolean is not true then raise exception 'Retry not idempotent';end if;
 begin
  perform public.bb_stock_clear_damaged_v2(p||'{"note":"different"}');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%request ID reused%' then raise;end if;end;
 begin
  perform public.bb_stock_clear_damaged_v2(p||'{"requestId":"CLEAR-2","locationCode":"Q"}');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%Location access denied%' then raise;end if;end;
 begin
  perform public.bb_stock_clear_damaged_v2(p||'{"requestId":"CLEAR-3","items":[{"productCode":"A","qty":1,"expiryDate":"2027-02-01"}]}');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%Insufficient damaged stock%' then raise;end if;end;
 w:=public.bb_stock_damage_post_inventory_writeoff(jsonb_build_object('transactionId',trx,'writeoffDate','2026-12-03'));
 if (w->>'writeoffValue')::numeric<>7.5 or (select count(*) from public.expenses)<>1 or (select count(*) from bb_inventory_v2.writeoff_link)<>1 then raise exception 'Actual writeoff mismatch %',w;end if;
 if (select sum(remaining_qty) from bb_inventory_v2.open_obligations where kind='WRITEOFF')<>0 then raise exception 'Unsettled writeoff';end if;
 begin
  perform public.bb_stock_damage_post_inventory_writeoff(jsonb_build_object('transactionId',trx,'writeoffDate','2026-12-03'));
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%already posted%' then raise;end if;end;
 j:=public.bb_stock_clear_damaged_v2(p||'{"requestId":"CLEAR-4","items":[{"productCode":"B","qty":2,"expiryDate":"2027-01-01"}]}');
 trx:=j->'lines'->0->>'transactionId';
 w:=public.bb_stock_damage_post_inventory_writeoff(jsonb_build_object('transactionId',trx,'writeoffDate','2026-12-03'));
 if (w->>'writeoffValue')::numeric<>0 or (select count(*) from public.expenses)<>1 or (select count(*) from bb_inventory_v2.writeoff_link)<>2 then raise exception 'Zero writeoff created expense or no audit link %',w;end if;
 j:=public.bb_stock_clear_damaged_v2(p||'{"requestId":"CLEAR-5","clearanceType":"EXCHANGE_FOR_GOOD_PRODUCTS","clientId":"SUP","exchangeDocumentNo":"EX-1","items":[{"productCode":"A","qty":1,"expiryDate":"2027-01-01"}]}');
 if (select exchange_value from public.stock_damage_exchange_items)<>2.5 or (select sum(remaining_value_usd) from bb_inventory_v2.open_obligations where kind='EXCHANGE')<>2.5 then raise exception 'Exchange claim not linked';end if;
 if (select sum(value_usd) from bb_inventory_v2.pool)<>(10::numeric) or (select sum(cogs_usd) from bb_inventory_v2.event)<>0 then raise exception 'Damage physically or economically misposted';end if;
end $$;
set constraints all immediate;
select bb_inventory_v2.assert_balanced();
rollback;
