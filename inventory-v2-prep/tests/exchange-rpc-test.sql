\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.locations values('P','Fixture Warehouse',true);
insert into public.staff values('STAFF-FIXTURE','Fixture staff','active');
insert into public.products values('A','A','unit',true,true,'PRODUCT'),('B','B','unit',true,true,'PRODUCT'),('C','Other','unit',true,true,'PRODUCT');
insert into public.clients values('SUP','Supplier','active');
insert into public.client_products values('SUP','A',true);
insert into public.product_groups values('G','Group'),('OTHER','Other');
insert into public.product_group_mapping values('A','G',true,'active'),('B','G',true,'active'),('C','OTHER',true,'active');
insert into public.stock_damage_clearance_types values('EXCHANGE_FOR_GOOD_PRODUCTS','Exchange',true);
select bb_inventory_v2.seed_opening('2026-12-01','EXCHANGE_RPC_FIXTURE','[{"product_code":"A","pool_key":"GOOD","qty":3,"value_usd":10}]',
 '[{"product_code":"A","pool_key":"GOOD","scope_key":"W:P","expiry_date":"2027-01-01","qty":3}]');
update bb_inventory_v2.control set enabled=true;
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,from_location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket,expiry_date)
 values('TRX-000001','2026-12-01','A',3,'P','P','P','STK-000001','STOCK_DAMAGE','WAREHOUSE_GOOD','DAMAGED','2027-01-01');
set constraints all immediate;
set constraints all deferred;
do $$
declare
 clear_payload jsonb:='{"movementType":"DAMAGE_CLEAR","requestId":"EX-CLEAR","activityDate":"2026-12-02","warehouseLocationCode":"P","clearanceType":"EXCHANGE_FOR_GOOD_PRODUCTS","clientId":"SUP","items":[{"productCode":"A","qty":3,"expiryDate":"2027-01-01"}]}';
 base jsonb:='{"movementType":"DAMAGE_EXCHANGE_RECEIVE","requestId":"EX-RECV-1","activityDate":"2026-12-03","warehouseLocationCode":"P"}';
 j jsonb; id bigint;req jsonb;
begin
 j:=public.bb_flow_save(clear_payload);
 if (j->>'carryingValueUsd')::numeric<>10 or j->>'flowDocument' is null then raise exception 'Flow clearance mismatch %',j;end if;
 select exchange_item_id into id from public.stock_damage_exchange_items where clearance_movement_id=j->>'movementId';
 req:=base||jsonb_build_object('items',jsonb_build_array(jsonb_build_object('exchangeItemId',id,'qty',1,'replacementProductCode','C','expiryDate','2027-03-01')));
 begin
  perform public.bb_flow_save(req);
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%same Product Group%' then raise;end if;end;
 req:=base||jsonb_build_object('items',jsonb_build_array(jsonb_build_object('exchangeItemId',id,'qty',1,'replacementProductCode','B','expiryDate','2027-03-01')));
 begin
  perform public.bb_stock_receive_damage_exchange(req-'requestId');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%requires request ID%' then raise;end if;end;
 j:=public.bb_flow_save(req);
 if (j->>'carryingValueUsd')::numeric<>3.333333 or (j->>'totalValue')::numeric<>3.33 then raise exception 'Partial exchange value mismatch %',j;end if;
 if (public.bb_flow_save(req)->>'duplicate')::boolean is not true then raise exception 'Flow retry not idempotent';end if;
 begin
  perform public.bb_flow_save(req||'{"note":"changed"}');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%ID reused%' then raise;end if;end;
 req:=base||'{"requestId":"EX-RECV-2"}'||jsonb_build_object('items',jsonb_build_array(jsonb_build_object('exchangeItemId',id,'qty',2,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate','2027-04-01'),jsonb_build_object('qty',1,'expiryDate','2027-05-01')))));
 j:=public.bb_flow_save(req);
 if (j->>'carryingValueUsd')::numeric<>6.666667 or (j->>'totalValue')::numeric<>6.67 then raise exception 'Final exchange residual mismatch %',j;end if;
 if (select exchange_value from public.stock_damage_exchange_items where exchange_item_id=id)<>10 or (select status from public.stock_damage_exchange_items where exchange_item_id=id)<>'COMPLETED' then raise exception 'Original exchange basis changed';end if;
 if (select sum(value_usd) from bb_inventory_v2.pool)<>10 or (select sum(remaining_value_usd) from bb_inventory_v2.open_obligations)<>0 then raise exception 'Exchange inventory/claim value not conserved';end if;
 if (select count(*) from bb_inventory_v2.lot where pool_key='GOOD' and qty>0 and scope_key='W:P')<>3 then raise exception 'Missing actual replacement expiry lots';end if;
 if (select sum(line_value) from public.stock_activity where movement_type='DAMAGE_EXCHANGE_RECEIVE')<>10 then raise exception 'Legacy cent residual not conserved';end if;
 if (select sum(qty) from public.bb_flow_expiry where request_id='EX-RECV-2' and product_code='A')<>2 then raise exception 'Flow expiry compatibility missing actual original SKU';end if;
 begin
  perform public.bb_flow_save(req||'{"requestId":"EX-OVER"}');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%already fully received%' then raise;end if;end;
end $$;
set constraints all immediate;
select bb_inventory_v2.assert_balanced();
rollback;
