\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.locations(location_code,location_name,active) values('P','Fixture',true),('Q','No access',true);
insert into public.staff(staff_id,staff_name,status) values('STAFF-FIXTURE','Fixture','active');
insert into public.app_users values(auth.uid(),'STAFF-FIXTURE',true);
insert into public.products(product_code,product_name,unit,active,track_stock,item_type) values('A','A','pcs',true,true,'PRODUCT'),('B','B','pcs',true,true,'PRODUCT');
insert into public.stock_batches(batch_id,location_code,status,batch_date) values('BE','P','OPEN',current_date-2),('DENIED','Q','OPEN',current_date-2);
insert into public.stock_batch_items(batch_id,product_code,purchased_issued_qty,zero_cost_issued_qty,issued_qty,purchased_pending_qty_snapshot,zero_cost_pending_qty_snapshot,pending_qty_snapshot)
 values('BE','A',2,1,3,2,1,3);
insert into public.stock_activity(transaction_id,batch_id,activity_date,product_code,qty,location_code,from_location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket)
 values('TRX-000001',null,current_date-2,'A',3,'P',null,'P','STK-000001','PURCHASE','EXTERNAL','WAREHOUSE_GOOD'),
 ('TRX-000002',null,current_date-2,'A',2,'P',null,'P','STK-000002','RECEIVE_FROM_CLIENT','EXTERNAL','WAREHOUSE_ZERO_COST'),
 ('TRX-000003','BE',current_date-2,'A',2,'P','P','P','STK-000003','BATCH_STOCK','WAREHOUSE_GOOD','BATCH_PENDING'),
 ('TRX-000004','BE',current_date-2,'A',1,'P','P','P','STK-000003','BATCH_STOCK','WAREHOUSE_ZERO_COST','BATCH_ZERO_COST'),
 ('TRX-000005',null,current_date-2,'B',2,'P',null,'P','STK-000004','PURCHASE','EXTERNAL','WAREHOUSE_GOOD'),
 ('TRX-000006',null,current_date-2,'B',2,'P',null,'P','STK-000005','RECEIVE_FROM_CLIENT','EXTERNAL','WAREHOUSE_ZERO_COST');
set constraints all immediate;
set constraints all deferred;
select bb_inventory_v2.seed_opening(current_date-1,'BATCH_EDIT_FIXTURE',
 '[{"product_code":"A","pool_key":"GOOD","qty":5,"value_usd":10},{"product_code":"B","pool_key":"GOOD","qty":4,"value_usd":8}]',
 jsonb_build_array(
  jsonb_build_object('product_code','A','pool_key','GOOD','scope_key','W:P','expiry_date',current_date+365,'qty',2),
  jsonb_build_object('product_code','A','pool_key','GOOD','scope_key','B:BE','expiry_date',current_date+365,'qty',3),
  jsonb_build_object('product_code','B','pool_key','GOOD','scope_key','W:P','expiry_date',current_date+366,'qty',4)));
update bb_inventory_v2.control set enabled=true;
do $$
declare p jsonb; r jsonb;
begin
 p:=jsonb_build_object('inventoryCostVersion',2,'batchId','BE','requestId','BEDIT-1','reason','Correct verified stock',
 'adjustments',jsonb_build_array(
 jsonb_build_object('productCode','A','deltaQty',-2,'expiryParts',jsonb_build_array(jsonb_build_object('expiryDate',current_date+365,'qty',2))),
 jsonb_build_object('productCode','B','deltaQty',3,'expiryParts',jsonb_build_array(jsonb_build_object('expiryDate',current_date+366,'qty',3)))));
 begin perform public.bb_stock_edit_batch_items(p-'inventoryCostVersion');raise exception 'MISSED';exception when others then if sqlerrm not like '%updated client%' then raise;end if;end;
 begin perform public.bb_stock_edit_batch_items(jsonb_set(p,'{adjustments,0,expiryParts,0,qty}','99'));raise exception 'MISSED';exception when others then if sqlerrm not like '%Insufficient expiry%' then raise;end if;end;
 r:=public.bb_stock_edit_batch_items(p);if r->>'success' is distinct from 'true' then raise exception 'Correction failed %',r;end if;
 set constraints all immediate;
 if (select pending_qty_snapshot from public.stock_batch_items where batch_id='BE' and product_code='A')<>1 or
 (select pending_qty_snapshot from public.stock_batch_items where batch_id='BE' and product_code='B')<>3 then raise exception 'Legacy snapshot mismatch';end if;
 if (select qty from bb_inventory_v2.lot where product_code='A' and scope_key='B:BE')<>1 or
 (select qty from bb_inventory_v2.lot where product_code='B' and scope_key='B:BE')<>3 then raise exception 'Unified lot mismatch';end if;
 if (select sum(value_usd) from bb_inventory_v2.pool)<>18 or (select sum(cogs_usd) from bb_inventory_v2.event)<>0 then raise exception 'Batch transfer changed value or COGS';end if;
 if (select count(*) from public.stock_batch_edit_audit)<>1 or (select count(*) from bb_inventory_v2.batch_edit_request)<>1 then raise exception 'Correction audit mismatch';end if;
 r:=public.bb_stock_edit_batch_items(p);if r->>'duplicate' is distinct from 'true' or r->>'movementId' is null then raise exception 'Retry failed';end if;
 begin perform public.bb_stock_edit_batch_items(jsonb_set(p,'{reason}','"Another reason"'));raise exception 'MISSED';exception when others then if sqlerrm not like '%reused%' then raise;end if;end;
 r:=public.bb_stock_batch_edit_options('BE');if r->>'inventoryCostVersion' is distinct from '2' or (r#>>'{batchPlan,A,quantity}')::numeric is distinct from 1 or (r#>>'{warehousePlan,B,quantity}')::numeric is distinct from 1 then raise exception 'Versioned options wrong %',r;end if;
 begin perform public.bb_stock_edit_batch_items(jsonb_set(jsonb_set(p,'{batchId}','"DENIED"'),'{requestId}','"BEDIT-2"'));raise exception 'MISSED';exception when others then if sqlerrm not like '%Location access denied%' then raise;end if;end;
 begin perform public.bb_stock_edit_batch_header('{"batchId":"BE"}');raise exception 'MISSED';exception when others then if sqlerrm not like '%required%' then raise;end if;end;
 begin perform public.bb_stock_edit_batch_location('{"batchId":"BE"}');raise exception 'MISSED';exception when others then if sqlerrm not like '%required%' then raise;end if;end;
 -- Authorized header-only correction does not overwrite original stock rows.
 insert into public.staff(staff_id,staff_name,status,position) values('IE-SALE','Salesman','active','salesman'),('IE-DRV','Driver','active','driver');
 r:=public.bb_stock_edit_batch_header('{"batchId":"BE","salesmanStaffId":"IE-SALE","driverStaffId":"IE-DRV","locationCode":"P","reason":"Fixture header","requestId":"HDR-1"}');
 if r->>'success'<>'true' or (select salesman_staff_id from public.stock_batches where batch_id='BE')<>'IE-SALE'
 or exists(select 1 from public.stock_activity where batch_id='BE' and salesman_staff_id='IE-SALE') then raise exception 'Header correction rewrote historic stock';end if;
 -- Location still requires the original access check and unused batch.
 begin perform public.bb_stock_edit_batch_location('{"batchId":"BE","locationCode":"Q","reason":"Fixture denied","requestId":"LOC-DENIED"}');raise exception 'MISSED';
 exception when others then if sqlerrm not like '%Location access denied%' then raise;end if;end;
 -- Once both locations are authorized, the original unused-batch
 -- restriction still applies, but the current header can change.
 execute 'create or replace function public.bb_has_location_access(text) returns boolean language sql stable as $f$ select $1 in (''P'',''Q'') $f$';
 r:=public.bb_stock_edit_batch_location('{"batchId":"BE","locationCode":"Q","reason":"Fixture authorized","requestId":"LOC-1"}');
 if r->>'success'<>'true' or (select location_code from public.stock_batches where batch_id='BE')<>'Q'
 or exists(select 1 from public.stock_activity where batch_id='BE' and (from_location_code='Q' or to_location_code='Q' or location_code='Q'))
 or (select sum(qty) from bb_inventory_v2.lot where scope_key='B:BE')<>4 then raise exception 'Location correction changed immutable movement or stock scope';end if;
 r:=public.bb_stock_edit_batch_location('{"batchId":"BE","locationCode":"Q","reason":"Fixture authorized","requestId":"LOC-1"}');
 if r->>'duplicate'<>'true' then raise exception 'Authorized route retry failed';end if;
 begin perform public.bb_stock_edit_batch_location('{"batchId":"BE","locationCode":"P","reason":"Fixture authorized","requestId":"LOC-1"}');raise exception 'MISSED';
 exception when others then if sqlerrm not like '%routing request reused%' then raise;end if;end;

end $$;
rollback;
