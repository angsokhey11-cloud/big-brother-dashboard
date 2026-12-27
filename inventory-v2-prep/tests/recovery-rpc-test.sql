\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.locations values('P','Fixture Warehouse',true);
insert into public.staff values('STAFF-FIXTURE','Fixture staff','active');
insert into public.products values('A','A','unit',true,true,'PRODUCT');
insert into public.clients values('SUP','Supplier','active');
insert into public.client_products values('SUP','A',true);
insert into public.stock_damage_clearance_types values('CLIENT_BUY_BACK','Return to Supplier',true);
select bb_inventory_v2.seed_opening('2026-12-01','RECOVERY_RPC_FIXTURE','[{"product_code":"A","pool_key":"GOOD","qty":3,"value_usd":10}]',
 '[{"product_code":"A","pool_key":"GOOD","scope_key":"W:P","expiry_date":"2027-01-01","qty":3}]');
update bb_inventory_v2.control set enabled=true;
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,from_location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket,expiry_date)
 values('TRX-000001','2026-12-01','A',1,'P','P','P','STK-000001','STOCK_DAMAGE','WAREHOUSE_GOOD','DAMAGED','2027-01-01');
set constraints all immediate;
set constraints all deferred;
do $$
declare j jsonb;id bigint;req jsonb;
begin
 j:=public.bb_flow_save('{"movementType":"DAMAGE_CLEAR","requestId":"REC-CLEAR","activityDate":"2026-12-02","warehouseLocationCode":"P","clearanceType":"CLIENT_BUY_BACK","clientId":"SUP","items":[{"productCode":"A","qty":1,"expiryDate":"2027-01-01"}]}');
 if (j->>'carryingValueUsd')::numeric<>3.333333 or (j->>'totalValue')::numeric<>3.33 then raise exception 'Recovery original cost mismatch';end if;
 select recovery_item_id into id from public.stock_damage_recovery_items;
 req:=jsonb_build_object('requestId','RP-1','recoveryItemId',id,'paymentDate','2026-12-03','currency','KHR','paymentAmount',4000,'exchangeRate',4000,'paymentMethod','Bank');
 j:=public.bb_stock_damage_record_recovery_payment(req);
 if (j->>'paymentAmountUSD')::numeric<>1 or (j->>'carryingValueSettledUsd')::numeric<>1.001001 then raise exception 'KHR recovery basis mismatch %',j;end if;
 if (public.bb_stock_damage_record_recovery_payment(req)->>'duplicate')::boolean is not true then raise exception 'Recovery request retry not idempotent';end if;
 begin
  perform public.bb_stock_damage_record_recovery_payment(req||'{"paymentAmount":8000}');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%request ID reused%' then raise;end if;end;
 begin
  perform public.bb_stock_damage_record_recovery_payment(req||'{"requestId":"OVER","currency":"USD","paymentAmount":3}');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%exceeds outstanding recovery%' then raise;end if;end;
 req:=req||'{"requestId":"RP-2","currency":"USD","paymentAmount":2.33,"exchangeRate":1,"paymentMethod":"Cash"}';
 j:=public.bb_stock_damage_record_recovery_payment(req);
 if (j->>'carryingValueRemainingUsd')::numeric<>0 or (j->>'status')<>'SETTLED' or (j->>'carryingValueSettledUsd')::numeric<>2.332332 then raise exception 'Final recovery residual mismatch %',j;end if;
 if (select sum(basis_usd) from bb_inventory_v2.recovery_payment_link)<>3.333333 or (select sum(paid_usd) from bb_inventory_v2.recovery_payment_link)<>3.33 then raise exception 'Recovery linked totals mismatch';end if;
 if (select count(*) from public.stock_damage_recovery_payments)<>2 or (select sum(remaining_value_usd) from bb_inventory_v2.open_obligations)<>0 or (select sum(cogs_usd) from bb_inventory_v2.event)<>0 or (select count(*) from public.expenses)<>0 then raise exception 'Duplicate or incorrect recovery posting';end if;
end $$;
set constraints all immediate;
select bb_inventory_v2.assert_balanced();
rollback;
