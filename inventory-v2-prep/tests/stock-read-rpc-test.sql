\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.locations(location_code,location_name,active) values('P','Test warehouse',true),('Q','Other location',true);
insert into public.staff(staff_id,staff_name,status) values('STAFF-FIXTURE','Tester','active');
insert into public.products(product_code, product_name, unit, active, track_stock, item_type) values('READ-SKU','Read fixture','pcs',true,true,'PRODUCT');
insert into public.stock_batches(batch_id,location_code,status,batch_date) values('READ-B','P','OPEN','2026-12-01'),('READ-OLD','P','CLOSED','2026-11-01');
insert into public.stock_batch_items(batch_id,product_code,purchased_pending_qty_snapshot,zero_cost_pending_qty_snapshot,issued_qty,pending_qty_snapshot)
 values('READ-B','READ-SKU',2,1,3,3),('READ-OLD','READ-SKU',0,0,1,0);
select bb_inventory_v2.seed_opening('2026-12-01','STOCK_READ_TEST',
 '[{"product_code":"READ-SKU","pool_key":"GOOD","qty":8,"value_usd":20},{"product_code":"READ-SKU","pool_key":"D:read-damage","qty":2,"value_usd":4}]',
 '[{"product_code":"READ-SKU","pool_key":"GOOD","scope_key":"W:P","expiry_date":"2027-01-01","qty":5},{"product_code":"READ-SKU","pool_key":"GOOD","scope_key":"B:READ-B","expiry_date":"2027-02-01","qty":3},{"product_code":"READ-SKU","pool_key":"D:read-damage","scope_key":"D:P","expiry_date":"2027-01-01","qty":2}]');
update bb_inventory_v2.control set enabled=true;
do $$
declare r jsonb; p jsonb; legacy jsonb;
begin
 r:=public.bb_stock_report_fast();
 if r->>'inventoryCostVersion' is distinct from '2' or (r#>>'{totals,goodValue}')::numeric is distinct from 20
 or (r#>>'{totals,damageValue}')::numeric is distinct from 4 or (r#>>'{totals,goodQty}')::numeric is distinct from 8 then raise exception 'Unified live stock totals differ: %',r;end if;
 select x into p from jsonb_array_elements(r->'products') x where x->>'productCode'='READ-SKU';
 if (p->>'warehouseQty')::numeric is distinct from 5 or (p->>'batchValue')::numeric is distinct from 7.5 or jsonb_array_length(p->'expiryLots')<>3 then raise exception 'Live scope/expiry valuation differs: %',p;end if;
 r:=public.bb_stock_adjustment_snapshot('P');
 select x into p from jsonb_array_elements(r->'products') x where x->>'productCode'='READ-SKU';
 if r->>'inventoryCostVersion' is distinct from '2' or (p->>'warehouseQty')::numeric is distinct from 5 or (p->>'stockValue')::numeric is distinct from 12.5 then raise exception 'Adjustment valuation differs: %',p;end if;
 r:=public.bb_stock_batch_report('READ-B',true)->'batch';
 if r->>'inventoryCostVersion' is distinct from '2' or (r#>>'{lines,0,expiryLots,0,qty}')::numeric is distinct from 3
 or (r#>>'{lines,0,inventoryValue}')::numeric is distinct from 7.5 then raise exception 'Batch valuation differs: %',r;end if;
 legacy:=public.bb_stock_batch_report('READ-OLD',true)->'batch';
 if legacy?'inventoryCostVersion' or (legacy->'lines'->0)?'expiryLots' then raise exception 'Closed batch history changed';end if;
 r:=public.bb_flow_plan_lots('D:P');
 if (r#>>'{READ-SKU,quantity}')::numeric is distinct from 2 or r#>>'{READ-SKU,lots,0,expiryDate}' is distinct from '2027-01-01' then raise exception 'Damaged lot read differs: %',r;end if;
 begin perform public.bb_flow_plan_lots('D:Q');raise exception 'D scope permission escaped';exception when others then if sqlerrm not like '%access denied%' then raise;end if;end;
 begin perform public.bb_stock_adjustment_snapshot('Q');raise exception 'Swap scope permission escaped';exception when others then if sqlerrm not like '%do not have access%' then raise;end if;end;
 update public.stock_batch_items set pending_qty_snapshot=2 where batch_id='READ-B';
 begin perform public.bb_stock_batch_report('READ-B',true);raise exception 'Unexpected batch mismatch success';exception when others then if sqlerrm not like '%Unified batch balance differs%' then raise;end if;end;
 perform set_config('bb.fixture.report_access','denied',true);
 begin perform public.bb_stock_report_fast();raise exception 'Unexpected report success';exception when others then if sqlerrm not like '%Stock Report access denied%' then raise;end if;end;
end $$;
rollback;
