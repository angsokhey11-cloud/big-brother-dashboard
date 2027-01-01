-- EMPTY isolated schema rehearsal ONLY. Never run on production.
-- Runner MUST explicitly target the disposable rehearsal project, never the parent.
-- The empty-database guard below is an additional defense, not a project ID check.
begin;
select set_config('bb_test.rehearsal','approved-empty-branch',true);
do $$begin
 if current_setting('bb_test.rehearsal',true) is distinct from 'approved-empty-branch'
 or exists(select from auth.users) or exists(select from public.stock_activity)
 or exists(select from public.invoices) or exists(select from public.products)
 or exists(select from bb_inventory_v2.event)
 or not exists(select from bb_inventory_v2.control where singleton and not enabled and snapshot_ref is null)
 then raise exception 'Requires a completely empty isolated rehearsal database';end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
insert into public.departments(department_code,department_name) values('IV2-DEP','Synthetic test');
insert into public.staff(staff_id,staff_name,staff_code,department_code,position) values('IV2-ST','Synthetic test','IV2-ST','IV2-DEP','salesman'),('IV2-DR','Synthetic driver','IV2-DR','IV2-DEP','driver'),('IV2-DR2','Synthetic other driver','IV2-DR2','IV2-DEP','driver');
insert into public.app_user_allowlist(email,role) values('iv2@example.invalid','admin');
insert into auth.users(id,email) values(auth.uid(),'iv2@example.invalid');
update public.app_users set staff_id='IV2-ST' where user_id=auth.uid();
insert into public.app_user_module_access(user_id,module_key,can_view,can_create,can_edit,can_approve)
select auth.uid(),x,true,true,true,true from unnest(array['Stock Management','route.stock-keyin','invoice_generator','invoice_history','action.invoice-history-cancel','invoice_reversal','expenses','purchase_history','route.sales-support-your-stock']) x;
insert into public.locations(location_code,location_name) values('PP-01','Synthetic warehouse'),('IV2-OTHER','Unauthorized location');
insert into public.app_user_location_access(user_id,location_code) values(auth.uid(),'PP-01');
insert into public.stock_cutover_state(state_id,ready,default_warehouse_location_code) values('MAIN',true,'PP-01');
insert into public.products(product_code,product_name,unit,price_usd) values('IV2-SKU','Synthetic product','bottle',5),('IV2-B','Replacement product','bottle',5),('IV2-C','Other product','bottle',5);
insert into public.product_groups(group_code,group_name) values('IV2-G','Synthetic group'),('IV2-OTHER-G','Other group');
insert into public.product_group_mapping(product_code,group_code,use_group) values('IV2-SKU','IV2-G',true),('IV2-B','IV2-G',true),('IV2-C','IV2-OTHER-G',true);
insert into public.clients(client_id,client_code,client_name) values('IV2-SUP','IV2-SUP','Synthetic supplier');
insert into public.client_products(client_product_id,client_id,product_code) values('IV2-MAP','IV2-SUP','IV2-SKU'),('IV2-MAP-B','IV2-SUP','IV2-B');
insert into public.customers(customer_id,customer_name,active,location_code) values('IV2-CUST','Synthetic customer',true,'PP-01');
insert into public.purchases(purchase_id,purchase_date,client_id,client_name_snapshot,subtotal,grand_total,payable,status,client_invoice_number)
values('IV2-PO',(now() at time zone 'Asia/Phnom_Penh')::date,'IV2-SUP','Synthetic supplier',24,24,24,'Active','IV2-SUP-1');
insert into public.purchase_items(purchase_item_id,purchase_id,line_no,client_id,product_code,product_name_snapshot,qty,promotion_qty,unit_snapshot,unit_price,amount,inventory_cost_amount,effective_unit_cost)
values('IV2-PI','IV2-PO',1,'IV2-SUP','IV2-SKU','Synthetic product',10,2,'bottle',2.4,24,24,2);
insert into public.purchase_items(purchase_item_id,purchase_id,line_no,client_id,product_code,product_name_snapshot,qty,promotion_qty,unit_snapshot,unit_price,amount,inventory_cost_amount,effective_unit_cost)
values('IV2-PIB','IV2-PO',2,'IV2-SUP','IV2-B','Replacement product',4,0,'bottle',1.6,6.4,6.4,1.6);
update public.purchases set subtotal=30.4,grand_total=30.4,payable=30.4 where purchase_id='IV2-PO';
insert into public.stock_damage_clearance_types(type_code,label) values('EXCHANGE_FOR_GOOD_PRODUCTS','Exchange'),('CLIENT_BUY_BACK','Return to Supplier');
select bb_inventory_v2.seed_opening(date_trunc('month',now() at time zone 'Asia/Phnom_Penh')::date,'EMPTY-STAGING-TEST','[]','[]');
update bb_inventory_v2.control set enabled=true where singleton;
do $$
declare day date:=(now() at time zone 'Asia/Phnom_Penh')::date; p jsonb;r jsonb;batch text;id bigint; n int;mid text;
begin
 p:=jsonb_build_object('movementType','PURCHASE','requestId','IV2-PUR','relatedPurchaseNo','IV2-PO','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('purchaseItemId','IV2-PI','productCode','IV2-SKU','qty',12,'expiryDate',day+60),
 jsonb_build_object('purchaseItemId','IV2-PIB','productCode','IV2-B','qty',4,'expiryDate',day+70)));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 -- The current production rule rejects unequal carrying costs before any stock changes.
 begin
  perform public.bb_stock_save_adjustment(jsonb_build_object('requestId','IV2-SWAP-REJECT','activityDate',day,'locationCode','PP-01','inventoryControllerStaffId','IV2-ST','reasonCode','SKU_SWAP',
   'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','direction','OUT','qty',1,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',day+60))),
    jsonb_build_object('productCode','IV2-B','direction','IN','qty',1,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',day+75))))));
  raise exception 'Unequal cost swap accepted';
 exception when others then if sqlerrm not like '%costs must match%' then raise;end if;end;
 if (select sum(qty) from bb_inventory_v2.pool)<>16 or (select sum(value_usd) from bb_inventory_v2.pool)<>30.4 then raise exception 'Rejected swap changed stock';end if;
 p:=jsonb_build_object('movementType','RECEIVE_FROM_CLIENT','requestId','IV2-FREE','clientId','IV2-SUP','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',3,'expiryParts',jsonb_build_array(jsonb_build_object('qty',3,'expiryDate',day+45)))));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 -- Value-preserving multi-SKU stock replacement; independent expiry dates.
 p:=jsonb_build_object('requestId','IV2-SWAP','activityDate',day,'locationCode','PP-01','inventoryControllerStaffId','IV2-ST','reasonCode','SKU_SWAP',
 'items',jsonb_build_array(
 jsonb_build_object('productCode','IV2-SKU','direction','OUT','qty',3,'expiryParts',jsonb_build_array(jsonb_build_object('qty',2,'expiryDate',day+45),jsonb_build_object('qty',1,'expiryDate',day+60))),
 jsonb_build_object('productCode','IV2-B','direction','IN','qty',3,'expiryParts',jsonb_build_array(jsonb_build_object('qty',3,'expiryDate',day+75)))));
 r:=public.bb_stock_save_adjustment(p);
 set constraints all immediate;set constraints all deferred;
 if (r->>'carryingValueUsd')::numeric is distinct from 4.8
 or (select sum(value_usd) from bb_inventory_v2.pool)<>30.4
 or (select sum(qty) from bb_inventory_v2.pool)<>19
 or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and qty=12 and value_usd=19.2)
 or not exists(select from bb_inventory_v2.pool where product_code='IV2-B' and qty=7 and value_usd=11.2)
 or exists(select from bb_inventory_v2.pool where product_code='IV2-C' and qty<>0)
 or public.bb_stock_save_adjustment(p)->>'duplicate' is distinct from 'true'
 then raise exception 'Swap conservation or retry failed: %',r;end if;
 p:=jsonb_build_object('movementType','BATCH_STOCK','requestId','IV2-ISSUE','activityDate',day,'warehouseLocationCode','PP-01','locationCode','PP-01','salesmanStaffId','IV2-ST','driverStaffId','IV2-DR','sellingDateFrom',day-1,'sellingDateTo',day+1,'expiryPlanVersion','1',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',6,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',day+45),jsonb_build_object('qty',5,'expiryDate',day+60))),
 jsonb_build_object('productCode','IV2-B','qty',2,'expiryParts',jsonb_build_array(jsonb_build_object('qty',2,'expiryDate',day+70)))));
 r:=public.bb_flow_save(p);batch:=r->>'batchId';
 set constraints all immediate;set constraints all deferred;
 -- Actual batch editor receives signed quantity deltas, not purchased/free input.
 p:=jsonb_build_object('inventoryCostVersion',2,'batchId',batch,'requestId','IV2-EDIT','reason','Correct verified batch issue',
 'adjustments',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','deltaQty',-2,'expiryParts',jsonb_build_array(jsonb_build_object('qty',2,'expiryDate',day+60))),
 jsonb_build_object('productCode','IV2-B','deltaQty',1,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',day+70)))));
 r:=public.bb_stock_edit_batch_items(p);
 set constraints all immediate;set constraints all deferred;
 if r->>'success' is distinct from 'true'
 or (select pending_qty_snapshot from public.stock_batch_items where batch_id=batch and product_code='IV2-SKU')<>4
 or (select pending_qty_snapshot from public.stock_batch_items where batch_id=batch and product_code='IV2-B')<>3
 or (select sum(value_usd) from bb_inventory_v2.pool)<>30.4
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>0
 or public.bb_stock_edit_batch_items(p)->>'duplicate' is distinct from 'true'
 then raise exception 'Batch editor conservation failed: %',r;end if;
 r:=public.bb_stock_batch_edit_options(batch);
 if (r#>>'{batchPlan,IV2-SKU,quantity}')::numeric is distinct from 4 or (r#>>'{batchPlan,IV2-B,quantity}')::numeric is distinct from 3 then raise exception 'Batch read plan failed: %',r;end if;
 -- A batch header may be edited without rewriting stock source rows.
 r:=public.bb_stock_edit_batch_header(jsonb_build_object('batchId',batch,'salesmanStaffId','IV2-ST','driverStaffId','IV2-DR2','locationCode','PP-01','reason','Verified header','requestId','IV2-HDR'));
 if r->>'success' is distinct from 'true' or (select driver_staff_id from public.stock_batches where batch_id=batch)<>'IV2-DR2' or exists(select from public.stock_activity where batch_id=batch and driver_staff_id='IV2-DR2') then raise exception 'Batch header failed: %',r;end if;
 -- Report actual dated damage, then receive each specific lot. Value is
 -- still in custody; neither report nor receipt is an expense or COGS.
 p:=jsonb_build_object('requestId','IV2-RPT','batchId',batch,'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',2,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',day+45),jsonb_build_object('qty',1,'expiryDate',day+60)))));
 r:=public.bb_salesman_report_batch_damage(p);
 set constraints all immediate;set constraints all deferred;
 if (select sum(qty) from bb_inventory_v2.lot where scope_key='D:HELD:'||batch)<>2
 or (select sum(value_usd) from bb_inventory_v2.pool where pool_key like 'D:%')<>3.2
 or (select pending_qty_snapshot from public.stock_batch_items where batch_id=batch and product_code='IV2-SKU')<>2
 or public.bb_salesman_report_batch_damage(p)->>'duplicate' is distinct from 'true'
 then raise exception 'Reported damage failed: %',r;end if;
 r:=public.bb_batch_damage_pending(batch);
 if (r->>'inventoryCostVersion')::int is distinct from 2 or jsonb_array_length(r->'items'->0->'expiryLots')<>2 then raise exception 'Held damage expiry plan failed: %',r;end if;
 p:=jsonb_build_object('movementType','STOCK_DAMAGE','damageSource','BATCH','damageEntry','reported','requestId','IV2-RECV1','batchId',batch,'activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',1,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',day+60)))));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 if (select sum(qty) from bb_inventory_v2.lot where scope_key='D:PP-01')<>1
 or (select sum(qty) from bb_inventory_v2.lot where scope_key='D:HELD:'||batch)<>1
 or (select received_qty from public.bb_batch_damage_reports where request_id='IV2-RPT')<>1
 or public.bb_flow_save(p)->>'duplicate' is distinct from 'true'
 then raise exception 'Partial reported damage receipt failed: %',r;end if;
 begin perform public.bb_flow_save(p||'{"requestId":"IV2-OVERRECV"}');raise exception 'Overreceipt passed';exception when others then if sqlerrm not like '%does not match documented%' then raise;end if;end;
 p:=jsonb_set(p||'{"requestId":"IV2-RECV2"}','{items,0,expiryParts,0,expiryDate}',to_jsonb((day+45)::text));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 if (select coalesce(sum(qty),0) from bb_inventory_v2.lot where scope_key='D:HELD:'||batch)<>0
 or (select received_qty from public.bb_batch_damage_reports where request_id='IV2-RPT')<>2 then raise exception 'Final reported damage receipt failed: %',r;end if;
 -- Exchange one damaged unit for the equivalent group SKU with real expiry.
 p:=jsonb_build_object('movementType','DAMAGE_CLEAR','requestId','IV2-EXCHANGE','activityDate',day,'warehouseLocationCode','PP-01','clearanceType','EXCHANGE_FOR_GOOD_PRODUCTS','clientId','IV2-SUP',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',1,'expiryDate',day+60)));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 if (r->>'carryingValueUsd')::numeric is distinct from 1.6 then raise exception 'Exchange clearance failed: %',r;end if;
 select exchange_item_id into strict id from public.stock_damage_exchange_items where clearance_movement_id=r->>'movementId';
 p:=jsonb_build_object('movementType','DAMAGE_EXCHANGE_RECEIVE','requestId','IV2-EX-RECV','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('exchangeItemId',id,'qty',1,'replacementProductCode','IV2-B','expiryDate',day+90)));
 begin perform public.bb_flow_save(jsonb_set(p,'{items,0,replacementProductCode}','"IV2-C"'));raise exception 'Wrong group accepted';exception when others then if sqlerrm not like '%same Product Group%' then raise;end if;end;
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 if (r->>'carryingValueUsd')::numeric is distinct from 1.6
 or not exists(select from bb_inventory_v2.lot where scope_key='W:PP-01' and product_code='IV2-B' and expiry_key=day+90 and qty=1)
 or (select status from public.stock_damage_exchange_items where exchange_item_id=id)<>'COMPLETED'
 or public.bb_flow_save(p)->>'duplicate' is distinct from 'true'
 then raise exception 'Exchange receipt failed: %',r;end if;
 -- Return the other damaged unit to supplier; settle the recovery across
 -- KHR and USD without manufacturing a sale or a second expense.
 p:=jsonb_build_object('movementType','DAMAGE_CLEAR','requestId','IV2-RECOVERY','activityDate',day,'warehouseLocationCode','PP-01','clearanceType','CLIENT_BUY_BACK','clientId','IV2-SUP',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',1,'expiryDate',day+45)));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 select recovery_item_id into strict id from public.stock_damage_recovery_items where clearance_movement_id=r->>'movementId';
 if (r->>'carryingValueUsd')::numeric is distinct from 1.6 then raise exception 'Recovery clearance failed: %',r;end if;
 p:=jsonb_build_object('requestId','IV2-REC-P1','recoveryItemId',id,'paymentDate',day,'currency','KHR','paymentAmount',4000,'exchangeRate',4000,'paymentMethod','Bank');
 r:=public.bb_stock_damage_record_recovery_payment(p);
 if (r->>'paymentAmountUSD')::numeric is distinct from 1 or (r->>'carryingValueSettledUsd')::numeric is distinct from 1
 or public.bb_stock_damage_record_recovery_payment(p)->>'duplicate' is distinct from 'true' then raise exception 'KHR recovery failed: %',r;end if;
 p:=p||'{"requestId":"IV2-REC-P2","currency":"USD","paymentAmount":0.6,"exchangeRate":1,"paymentMethod":"Cash"}';
 r:=public.bb_stock_damage_record_recovery_payment(p);
 if (r->>'carryingValueRemainingUsd')::numeric is distinct from 0 or r->>'status' is distinct from 'SETTLED'
 or (select sum(paid_usd) from bb_inventory_v2.recovery_payment_link)<>1.6
 or (select count(*) from public.stock_damage_recovery_payments)<>2
 or (select sum(value_usd) from bb_inventory_v2.pool)<>28.8
 or (select coalesce(sum(cogs_usd),0) from bb_inventory_v2.event)<>0
 or exists(select from public.expenses)
 then raise exception 'Final recovery conservation failed: %',r;end if;
 perform bb_inventory_v2.assert_balanced();
end $$;
set constraints all immediate;
select 'PASS' as result,(select count(*) from bb_inventory_v2.event) events,(select sum(qty) from bb_inventory_v2.pool) qty,(select sum(value_usd) from bb_inventory_v2.pool) value_usd,(select sum(paid_usd) from bb_inventory_v2.recovery_payment_link) recovered_usd;
rollback;
