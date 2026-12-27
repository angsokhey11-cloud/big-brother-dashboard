\set ON_ERROR_STOP on
begin;
create table public.bb_batch_damage_reports(report_id bigint generated always as identity primary key,request_id text not null,batch_id text not null,product_code text not null,reported_qty numeric not null, received_qty numeric not null default 0,reporter_staff_id text,reporter_user_id uuid,reported_at timestamptz default now(),note text,movement_id text,unique(request_id,product_code),check(received_qty between 0 and reported_qty));
create table public.bb_batch_damage_receipts(receipt_id bigint generated always as identity primary key,request_id text,report_id bigint references public.bb_batch_damage_reports,qty numeric check(qty>0),receiver_user_id uuid,receiver_staff_id text,movement_id text,note text,unique(request_id,report_id));
alter table public.stock_batches add column if not exists damaged_qty numeric default 0;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.locations(location_code,location_name,active) values('P','Fixture',true);
insert into public.staff(staff_id,staff_name,status) values('STAFF-FIXTURE','Fixture','active');
insert into public.app_users(user_id,staff_id,active) values(auth.uid(),'STAFF-FIXTURE',true);
insert into public.products(product_code,product_name,unit,active,track_stock,item_type) values('A','A','pcs',true,true,'PRODUCT');
insert into public.stock_batches(batch_id,location_code,status,batch_date,salesman_staff_id,salesman_name_snapshot) values('DAMAGE-B','P','OPEN',current_date-1,'STAFF-FIXTURE','Fixture');
insert into public.stock_batch_items(batch_id,product_code,purchased_issued_qty,zero_cost_issued_qty,issued_qty,purchased_pending_qty_snapshot,zero_cost_pending_qty_snapshot,pending_qty_snapshot,damaged_qty) values('DAMAGE-B','A',2,4,6,2,4,6,0);
select bb_inventory_v2.seed_opening(current_date-1,'HELD_DAMAGE_FIXTURE',
 '[{"product_code":"A","pool_key":"GOOD","qty":6,"value_usd":18}]',
 jsonb_build_array(jsonb_build_object('product_code','A','pool_key','GOOD','scope_key','B:DAMAGE-B','expiry_date',current_date-2,'qty',2),
 jsonb_build_object('product_code','A','pool_key','GOOD','scope_key','B:DAMAGE-B','expiry_date',current_date+10,'qty',4)));
update bb_inventory_v2.control set enabled=true;
do $$
declare p jsonb;r jsonb;m text; q jsonb; receipt jsonb; rm text;
begin
 p:=jsonb_build_object('requestId','DR1','batchId','DAMAGE-B','items',jsonb_build_array(jsonb_build_object('productCode','A','qty',3,'expiryParts',jsonb_build_array(jsonb_build_object('qty',2,'expiryDate',current_date-2),jsonb_build_object('qty',1,'expiryDate',current_date+10)))));
 r:=public.bb_salesman_report_batch_damage(p); m:=r->>'movementId';
 set constraints all immediate;set constraints all deferred;
 if (public.bb_batch_damage_pending('DAMAGE-B')->>'inventoryCostVersion')<>'2' or
  jsonb_array_length(public.bb_batch_damage_pending('DAMAGE-B')->'items'->0->'expiryLots')<>2 or
  (public.bb_batch_damage_pending('DAMAGE-B')->'goodExpiryLots'->'A'->0->>'qty')::numeric<>3 then raise exception 'Reported damage read plan mismatch';end if;
 if r->>'success'<>'true' or (select sum(qty) from bb_inventory_v2.lot where scope_key='D:HELD:DAMAGE-B')<>3
  or (select sum(value_usd) from bb_inventory_v2.pool where pool_key like 'D:%')<>9
  or (select pending_qty_snapshot from public.stock_batch_items where batch_id='DAMAGE-B')<>3
  or (select purchased_pending_qty_snapshot from public.stock_batch_items where batch_id='DAMAGE-B')<>0
  or (select zero_cost_pending_qty_snapshot from public.stock_batch_items where batch_id='DAMAGE-B')<>3 then raise exception 'Damage report quantity/value mismatch';end if;
 if (public.bb_salesman_report_batch_damage(p)->>'duplicate')<>'true' then raise exception 'Duplicate report failed';end if;
 begin perform public.bb_salesman_report_batch_damage(p||'{"note":"changed"}');raise exception 'MISSED';exception when others then if sqlerrm not like '%reused%' then raise;end if;end;
 q:=jsonb_build_object('requestId','DR2','batchId','DAMAGE-B','items',jsonb_build_array(jsonb_build_object('productCode','A','qty',1)));
 begin perform public.bb_salesman_report_batch_damage(q);raise exception 'MISSED';exception when others then if sqlerrm not like '%Explicit damage expiry%' then raise;end if;end;
 q:=jsonb_build_object('requestId','DR2','batchId','DAMAGE-B','items',jsonb_build_array(jsonb_build_object('productCode','A','qty',1,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',current_date+10)))));
 perform public.bb_salesman_report_batch_damage(q);
 set constraints all immediate;set constraints all deferred;
 receipt:=jsonb_build_object('requestId','RC1','batchId','DAMAGE-B','warehouseLocationCode','P','items',jsonb_build_array(jsonb_build_object('productCode','A','qty',2,'expiryParts',jsonb_build_array(jsonb_build_object('qty',2,'expiryDate',current_date+10)))));
 r:=public.bb_flow_save(receipt||'{"movementType":"STOCK_DAMAGE","damageSource":"BATCH","damageEntry":"reported"}'::jsonb);receipt:=receipt||'{"movementType":"STOCK_DAMAGE","damageSource":"BATCH","damageEntry":"reported"}'::jsonb;rm:=r->>'movementId';
 set constraints all immediate;set constraints all deferred;
 if r->>'success'<>'true' or (select sum(qty) from bb_inventory_v2.lot where scope_key='D:P')<>2
  or (select sum(qty) from bb_inventory_v2.lot where scope_key='D:HELD:DAMAGE-B')<>2
  or (select sum(value_usd) from bb_inventory_v2.pool where pool_key like 'D:%')<>12
  or (select pending_qty_snapshot from public.stock_batch_items where batch_id='DAMAGE-B')<>2
  or (select received_qty from public.bb_batch_damage_reports where request_id='DR1')<>1
  or (select received_qty from public.bb_batch_damage_reports where request_id='DR2')<>1
  or (select line_value from public.stock_activity where movement_id=rm)<>6 then raise exception 'Receipt did not preserve original pool/report/quantity';end if;
 perform bb_inventory_v2.map_damage_receipt(jsonb_build_array('damage',rm,'A')::text);
 if (select sum(qty) from bb_inventory_v2.damage_receipt_part where source_movement=rm)<>2 then raise exception 'Receipt attribution missing';end if;
 if (public.bb_stock_receive_reported_batch_damage(receipt)->>'duplicate')<>'true' then raise exception 'Duplicate receipt failed';end if;
 begin perform public.bb_stock_receive_reported_batch_damage(receipt||'{"note":"changed"}');raise exception 'MISSED';exception when others then if sqlerrm not like '%reused%' then raise;end if;end;
 begin perform public.bb_stock_receive_reported_batch_damage(receipt||'{"requestId":"RC2"}');raise exception 'MISSED';exception when others then if sqlerrm not like '%does not match documented%' then raise;end if;end;
 if exists(select 1 from public.stock_movement_requests where request_id='RC2') or (select sum(qty) from bb_inventory_v2.lot where scope_key='D:P')<>2 then raise exception 'Invalid receipt not rolled back';end if;
 perform bb_inventory_v2.assert_balanced();
end $$;
rollback;
