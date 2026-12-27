\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.locations(location_code,location_name,active) values('P','Fixture',true),('Q','Not authorized',true);
insert into public.staff(staff_id,staff_name,status) values('STAFF-FIXTURE','Fixture','active');
insert into public.products(product_code,product_name,unit,active,track_stock,item_type) values('A','A','pcs',true,true,'PRODUCT');
insert into public.stock_batches(batch_id,location_code,status,batch_date) values('EXP-B','P','OPEN',current_date-1);
insert into public.stock_batch_items(batch_id,product_code,purchased_issued_qty,zero_cost_issued_qty,issued_qty,purchased_pending_qty_snapshot,zero_cost_pending_qty_snapshot,pending_qty_snapshot) values('EXP-B','A',2,1,3,2,1,3);
insert into public.stock_activity(transaction_id,batch_id,activity_date,product_code,qty,location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket)
values('TRX-000001',null,current_date-1,'A',6,'P','P','STK-000001','PURCHASE','EXTERNAL','WAREHOUSE_GOOD');
set constraints all immediate;set constraints all deferred;
select bb_inventory_v2.seed_opening(current_date-1,'EXPIRY_FIXTURE',
 '[{"product_code":"A","pool_key":"GOOD","qty":9,"value_usd":18}]',
 jsonb_build_array(jsonb_build_object('product_code','A','pool_key','GOOD','scope_key','B:EXP-B','expiry_date',current_date+10,'qty',3),
 jsonb_build_object('product_code','A','pool_key','GOOD','scope_key','W:P','expiry_date',current_date-2,'qty',4),
 jsonb_build_object('product_code','A','pool_key','GOOD','scope_key','W:P','expiry_date',current_date+15,'qty',2)));
do $$declare p jsonb;r jsonb;begin
 p:=jsonb_build_object('adjustmentType','EXPIRY','requestId','EXP-1','scope','W:P','productCode','A','fromExpiry',current_date-2,'toExpiry',current_date+10,'qty',4,'reason','Printed date verified');
 begin perform public.bb_stock_save_adjustment(p);raise exception 'MISSED';exception when others then if sqlerrm not like '%requires Inventory V2%' then raise;end if;end;
 update bb_inventory_v2.control set enabled=true;
 r:=public.bb_stock_save_adjustment(p);
 if r->>'success'<>'true' or (r->>'fromQty')::numeric<>0 or (r->>'toQty')::numeric<>4
  or (select value_usd from bb_inventory_v2.pool where product_code='A' and pool_key='GOOD')<>18
  or (select count(*) from public.stock_activity)<>1 or (select count(*) from public.bb_audit_log where reference_no='EXP-1')<>1
  or (select sum(cogs_usd) from bb_inventory_v2.event)<>0 or (select sum(expense_usd) from bb_inventory_v2.event)<>0 then raise exception 'Expiry adjustment changed quantity/value/history';end if;
 if public.bb_stock_save_adjustment(p)->>'duplicate'<>'true' then raise exception 'Expiry retry failed';end if;
 begin perform public.bb_stock_save_adjustment(p||'{"qty":3}');raise exception 'MISSED';exception when others then if sqlerrm not like '%request reused%' then raise;end if;end;
 begin perform public.bb_stock_save_adjustment(p||'{"requestId":"EXP-2"}');raise exception 'MISSED';exception when others then if sqlerrm not like '%Available expiry quantity changed%' then raise;end if;end;
 p:=jsonb_build_object('adjustmentType','EXPIRY','requestId','EXP-3','scope','B:EXP-B','productCode','A','fromExpiry',current_date+10,'toExpiry',current_date+20,'qty',1,'reason','Verified printed date');
 r:=public.bb_stock_save_adjustment(p);
 if r->>'success'<>'true' or (r->>'fromQty')::numeric<>2 or (r->>'toQty')::numeric<>1 or (select pending_qty_snapshot from public.stock_batch_items where batch_id='EXP-B')<>3 then raise exception 'Batch expiry correction changed counters';end if;
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
 begin perform public.bb_stock_save_adjustment(p||'{"requestId":"EXP-DENY"}');raise exception 'MISSED';exception when others then if sqlerrm not like '%access denied%' then raise;end if;end;
 perform bb_inventory_v2.assert_balanced();
end $$;
rollback;
