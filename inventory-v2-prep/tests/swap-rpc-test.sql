\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.locations values('P','Fixture Warehouse',true);
insert into public.staff values('STAFF-FIXTURE','Fixture staff','active');
insert into public.products values('A','A','unit',true,true,'PRODUCT'),('B','B','unit',true,true,'PRODUCT'),('C','C','unit',true,true,'PRODUCT');
-- Opening legacy data corresponds exactly to unified opening pool scope.
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket)
 values('TRX-000001','2026-11-30','A',2,'P','P','STK-000001','PURCHASE','EXTERNAL','WAREHOUSE_GOOD'),
 ('TRX-000002','2026-11-30','A',2,'P','P','STK-000002','RECEIVE_FROM_CLIENT','EXTERNAL','WAREHOUSE_ZERO_COST');
-- Make opening legacy insert triggers run while disabled, before enabling.
set constraints all immediate;
set constraints all deferred;
select bb_inventory_v2.seed_opening('2026-12-01','SWAP_RPC_FIXTURE','[{"product_code":"A","pool_key":"GOOD","qty":4,"value_usd":10}]',
 '[{"product_code":"A","pool_key":"GOOD","scope_key":"W:P","expiry_date":"2027-01-01","qty":2},{"product_code":"A","pool_key":"GOOD","scope_key":"W:P","expiry_date":"2027-02-01","qty":2}]');
update bb_inventory_v2.control set enabled=true;
do $$
declare j jsonb; p jsonb:='{"requestId":"SWAP-1","activityDate":"2026-12-01","locationCode":"P","inventoryControllerStaffId":"STAFF-FIXTURE","reasonCode":"SKU_SWAP","items":[{"productCode":"A","direction":"OUT","qty":3,"expiryParts":[{"expiryDate":"2027-01-01","qty":2},{"expiryDate":"2027-02-01","qty":1}]},{"productCode":"B","direction":"IN","qty":1,"expiryParts":[{"expiryDate":"2027-03-01","qty":1}]},{"productCode":"C","direction":"IN","qty":2,"expiryParts":[{"expiryDate":"2027-04-01","qty":2}]}]}';
begin
 begin
  perform public.bb_stock_save_adjustment(p-'requestId');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%requires request ID%' then raise;end if;end;
 j:=public.bb_stock_save_adjustment(p);
 if j->>'inventoryCostVersion'<>'2' or (j->>'carryingValueUsd')::numeric<>7.5 then raise exception 'Swap RPC value %',j;end if;
 if (select sum(value_usd) from bb_inventory_v2.pool)<>10 then raise exception 'Lost value';end if;
 if (select sum(line_value) from public.stock_activity where movement_id=j->>'movementId')<>0 then raise exception 'Unbalanced compatibility ledger';end if;
 if (select sum(qty) from public.stock_activity where movement_id=j->>'movementId' and from_bucket='WAREHOUSE_ZERO_COST')<>2 then raise exception 'Missing zero technical deduction';end if;
 if (select sum(qty) from public.stock_activity where movement_id=j->>'movementId' and from_bucket='WAREHOUSE_GOOD')<>1 then raise exception 'Missing purchased technical deduction';end if;
 if (select count(*) from bb_inventory_v2.bridge_row)<>4 then raise exception 'Missing legacy row mapping';end if;
 if (public.bb_stock_save_adjustment(p)->>'duplicate')::boolean is not true then raise exception 'Retry not idempotent';end if;
 begin
  perform public.bb_stock_save_adjustment(p||'{"note":"different"}');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%ID reused%' then raise;end if;end;
 begin
  perform public.bb_stock_save_adjustment(p||'{"requestId":"SWAP-2","locationCode":"UNASSIGNED"}');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%not active%' then raise;end if;end;
 begin
  perform public.bb_stock_save_adjustment(p||'{"requestId":"SWAP-3","items":[{"productCode":"A","direction":"OUT","qty":1},{"productCode":"B","direction":"IN","qty":1}]}');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%expiry plan%' then raise;end if;end;
end $$;
-- Deferred trigger must recognize all the authorized rows: no second posting.
set constraints all immediate;
select bb_inventory_v2.assert_balanced();
rollback;
