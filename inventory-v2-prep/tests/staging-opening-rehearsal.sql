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
values('IV2-PO',date_trunc('month',now() at time zone 'Asia/Phnom_Penh')::date-1,'IV2-SUP','Synthetic supplier',24,24,24,'Active','IV2-SUP-1');
insert into public.purchase_items(purchase_item_id,purchase_id,line_no,client_id,product_code,product_name_snapshot,qty,promotion_qty,unit_snapshot,unit_price,amount,inventory_cost_amount,effective_unit_cost)
values('IV2-PI','IV2-PO',1,'IV2-SUP','IV2-SKU','Synthetic product',10,2,'bottle',2.4,24,24,2);
insert into public.purchase_items(purchase_item_id,purchase_id,line_no,client_id,product_code,product_name_snapshot,qty,promotion_qty,unit_snapshot,unit_price,amount,inventory_cost_amount,effective_unit_cost)
values('IV2-PIB','IV2-PO',2,'IV2-SUP','IV2-B','Replacement product',4,0,'bottle',3,12,12,3);
update public.purchases set subtotal=36,grand_total=36,payable=36 where purchase_id='IV2-PO';
insert into public.stock_damage_clearance_types(type_code,label) values('EXCHANGE_FOR_GOOD_PRODUCTS','Exchange'),('CLIENT_BUY_BACK','Return to Supplier');
-- All pre-cutover rows here are synthetic. First exercise real old writers.
do $$
declare cut date:=date_trunc('month',now() at time zone 'Asia/Phnom_Penh')::date;
 day date:=(now() at time zone 'Asia/Phnom_Penh')::date; old date:=cut-1; exp date:=day+60;
 p jsonb;r jsonb;batch text;loan text;ob jsonb;dmg jsonb;pool jsonb;lots jsonb;
 ex bigint;rec bigint;held_id bigint;writeoff_ref text;held jsonb;old_events bigint;loan_basis numeric;dmg_qty numeric;orig numeric;
begin
 p:=jsonb_build_object('movementType','PURCHASE','requestId','IV2-OLD-PUR','relatedPurchaseNo','IV2-PO','activityDate',old,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('purchaseItemId','IV2-PI','productCode','IV2-SKU','qty',12,'expiryDate',exp),
 jsonb_build_object('purchaseItemId','IV2-PIB','productCode','IV2-B','qty',4,'expiryDate',exp)));
 r:=public.bb_flow_save(p);
 p:=jsonb_build_object('movementType','BATCH_STOCK','requestId','IV2-OLD-BATCH','activityDate',old,'warehouseLocationCode','PP-01','locationCode','PP-01','salesmanStaffId','IV2-ST','driverStaffId','IV2-DR','sellingDateFrom',old,'sellingDateTo',day+1,'expiryPlanVersion','1',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',4,'expiryParts',jsonb_build_array(jsonb_build_object('qty',4,'expiryDate',exp)))));
 r:=public.bb_flow_save(p);batch:=r->>'batchId';
 p:=jsonb_build_object('movementType','CUSTOMER_BORROW','requestId','IV2-OLD-LOAN','batchId',batch,'customerId','IV2-CUST','activityDate',old,
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',3,'expiryDate',exp,'expiryParts',jsonb_build_array(jsonb_build_object('qty',3,'expiryDate',exp)))));
 r:=public.bb_flow_save(p);loan:=r->>'borrowId';
 p:=jsonb_build_object('movementType','CUSTOMER_BORROW_CLEAR','requestId','IV2-OLD-LOAN-PART','borrowId',loan,'batchId',batch,'activityDate',old,
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',1,'expiryDate',exp,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',exp)))));
 r:=public.bb_flow_save(p);
 p:=jsonb_build_object('movementType','STOCK_DAMAGE','damageSource','WAREHOUSE','requestId','IV2-OLD-DMG','activityDate',old,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',5,'expiryDate',exp,'expiryParts',jsonb_build_array(jsonb_build_object('qty',5,'expiryDate',exp)))));
 r:=public.bb_flow_save(p);
 -- Use the real old clearance and recovery writers to create partially
 -- settled historical obligations. They must not be recognized again.
 p:=jsonb_build_object('movementType','DAMAGE_CLEAR','requestId','IV2-OLD-EX','activityDate',old,'warehouseLocationCode','PP-01','clearanceType','EXCHANGE_FOR_GOOD_PRODUCTS','clientId','IV2-SUP',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',2,'expiryDate',exp)));
 r:=public.bb_flow_save(p);
 select exchange_item_id into strict ex from public.stock_damage_exchange_items where clearance_movement_id=r->>'movementId';
 r:=public.bb_flow_save(jsonb_build_object('movementType','DAMAGE_EXCHANGE_RECEIVE','requestId','IV2-OLD-EX-PART','activityDate',old,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('exchangeItemId',ex,'qty',1,'replacementProductCode','IV2-B','expiryDate',exp))));
 p:=p||'{"requestId":"IV2-OLD-REC","clearanceType":"CLIENT_BUY_BACK"}';
 r:=public.bb_flow_save(p);
 select recovery_item_id into strict rec from public.stock_damage_recovery_items where clearance_movement_id=r->>'movementId';
 r:=public.bb_stock_damage_record_recovery_payment(jsonb_build_object('requestId','IV2-OLD-REC-PART','recoveryItemId',rec,'paymentDate',old,'currency','USD','paymentAmount',1,'exchangeRate',1,'paymentMethod','Cash'));
 -- V1 unposted writeoff of replacement SKU; the future accounting action
 -- is carried as an obligation, never a second stock disposal.
 insert into public.stock_damage_clearance_types(type_code,label) values('DEDUCT_AS_COST','Deduct as Cost');
 insert into public.expense_categories(expense_category_id,category_name,expense_type) values('IV2-IWO','Inventory Write-Off','OPERATING EXPENSE');
 r:=public.bb_flow_save(jsonb_build_object('movementType','STOCK_DAMAGE','damageSource','WAREHOUSE','requestId','IV2-OLD-DMGB','activityDate',old,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-B','qty',1,'expiryDate',exp))));
 r:=public.bb_flow_save(jsonb_build_object('movementType','DAMAGE_CLEAR','requestId','IV2-OLD-WRITEOFF','activityDate',old,'warehouseLocationCode','PP-01','clearanceType','DEDUCT_AS_COST',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-B','qty',1,'expiryDate',exp))));
 writeoff_ref:=r->'lines'->0->>'transactionId';
 set constraints all immediate;set constraints all deferred;
 if exists(select from bb_inventory_v2.event) then raise exception 'V1 path incorrectly generated V2 history';end if;
 -- Legacy reported damage used the database current date, so set the
 -- date on ONLY the synthetic fixture to simulate an already-existing
 -- pre-cutover report. The actual V1 reporting RPC updates batch counters.
 r:=public.bb_salesman_report_batch_damage(jsonb_build_object('requestId','IV2-OLD-HELD','batchId',batch,'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',1))));
 select report_id into strict held_id from public.bb_batch_damage_reports where request_id='IV2-OLD-HELD';
 update public.stock_activity set activity_date=old where movement_id=(select movement_id from public.bb_batch_damage_reports where report_id=held_id);
 update public.bb_batch_damage_reports set reported_at=old::timestamp where report_id=held_id;
 held:=jsonb_build_array(jsonb_build_object('report_id',held_id,'pool_key','D:HELD-OPEN','evidence_ref','synthetic-held'));
 set constraints all immediate;set constraints all deferred;
 -- Test approved valuation: warehouse 3 SKU, batch 5 SKU, B warehouse 4;
 -- one damaged SKU remains. Loan orig basis from actual legacy register.
 select round(borrowed_qty*cost_basis_snapshot,6) into loan_basis from public.stock_customer_borrow_items where borrow_id=loan;
 select jsonb_agg(x) into ob from (
 select jsonb_build_object('kind','BORROW','source_ref',loan,'product_code','IV2-SKU','original_value_usd',loan_basis,'settled_basis_usd',round(loan_basis/3,6),'evidence_ref','synthetic-loan') x
 union all select jsonb_build_object('kind','EXCHANGE','source_ref',clearance_transaction_id,'product_code',product_code,'original_value_usd',exchange_value,'settled_basis_usd',exchange_value/2,'evidence_ref','synthetic-exchange') from public.stock_damage_exchange_items where exchange_item_id=ex
 union all select jsonb_build_object('kind','RECOVERY','source_ref',clearance_transaction_id,'product_code',product_code,'original_value_usd',recovery_value,'settled_basis_usd',recovered_amount_usd,'evidence_ref','synthetic-recovery') from public.stock_damage_recovery_items where recovery_item_id=rec
 union all select jsonb_build_object('kind','WRITEOFF','source_ref',transaction_id,'product_code',product_code,'original_value_usd',round(line_value,2),'settled_basis_usd',0,'evidence_ref','synthetic-writeoff') from public.stock_activity where transaction_id=writeoff_ref
 ) v;
 select jsonb_agg(jsonb_build_object('source_transaction',a.transaction_id,'scope_key','D:PP-01','pool_key','D:OPENING','expiry_date',exp,'qty',a.qty-coalesce(c.qty,0),'evidence_ref','synthetic-damage')) into dmg
 from public.stock_activity a left join(select damage_transaction_id,sum(allocated_qty) qty from public.stock_damage_clear_allocations group by 1)c on c.damage_transaction_id=a.transaction_id
 where a.movement_type='STOCK_DAMAGE' and a.to_bucket='DAMAGED' and a.qty>coalesce(c.qty,0);
 pool:='[{"product_code":"IV2-SKU","pool_key":"GOOD","qty":8,"value_usd":24},{"product_code":"IV2-B","pool_key":"GOOD","qty":4,"value_usd":12},{"product_code":"IV2-SKU","pool_key":"D:OPENING","qty":1,"value_usd":2},{"product_code":"IV2-SKU","pool_key":"D:HELD-OPEN","qty":1,"value_usd":3}]';
 lots:=jsonb_build_array(jsonb_build_object('product_code','IV2-SKU','pool_key','GOOD','scope_key','W:PP-01','expiry_date',exp,'qty',3),
 jsonb_build_object('product_code','IV2-SKU','pool_key','GOOD','scope_key','B:'||batch,'expiry_date',exp,'qty',5),
 jsonb_build_object('product_code','IV2-B','pool_key','GOOD','scope_key','W:PP-01','expiry_date',exp,'qty',4),
 jsonb_build_object('product_code','IV2-SKU','pool_key','D:OPENING','scope_key','D:PP-01','expiry_date',exp,'qty',1),
 jsonb_build_object('product_code','IV2-SKU','pool_key','D:HELD-OPEN','scope_key','D:HELD:'||batch,'expiry_date',exp,'qty',1));
 begin perform bb_inventory_v2.seed_approved_opening(cut,'synthetic-opening',jsonb_set(pool,'{0,qty}','9'),jsonb_set(lots,'{0,qty}','4'),'[]',ob,dmg,held,'synthetic-approval');raise exception 'Quantity discrepancy accepted';exception when others then if sqlerrm not like '%Opening warehouse or damage quantity differs%' then raise;end if;end;
 if exists(select from bb_inventory_v2.pool) then raise exception 'Failed quantity check partially seeded';end if;
 begin perform bb_inventory_v2.seed_approved_opening(cut,'synthetic-opening',pool,lots,'[]','[]',dmg,held,'synthetic-approval');raise exception 'Incomplete obligations accepted';exception when others then if sqlerrm not like '%Unapproved historical outstanding obligation%' then raise;end if;end;
 if exists(select from bb_inventory_v2.pool) then raise exception 'Failed opening partially seeded';end if;
 r:=bb_inventory_v2.seed_approved_opening(cut,'synthetic-opening',pool,lots,'[]',ob,dmg,held,'synthetic-approval');
 if r->>'enabled'<>'false' or exists(select from bb_inventory_v2.event) or (select sum(value_usd) from bb_inventory_v2.pool)<>41
 or (select count(*) from bb_inventory_v2.obligation where source_event is null and opening_ref='synthetic-opening')<>4
 or (select sum(remaining_qty) from bb_inventory_v2.open_obligations where kind='BORROW')<>2
 then raise exception 'Opening unexpectedly posted history or mismatched: %',r;end if;
 if has_schema_privilege('authenticated','bb_inventory_v2','USAGE') or has_function_privilege('authenticated','bb_inventory_v2.seed_approved_opening(date,text,jsonb,jsonb,jsonb,jsonb,jsonb,jsonb,text)','EXECUTE')
 or has_function_privilege('anon','bb_inventory_v2.seed_approved_opening(date,text,jsonb,jsonb,jsonb,jsonb,jsonb,jsonb,text)','EXECUTE')
 then raise exception 'Opening is app callable';end if;
 begin perform bb_inventory_v2.seed_approved_opening(cut,'duplicate',pool,lots,'[]',ob,dmg,held,'synthetic-approval');raise exception 'Duplicate opening accepted';exception when others then if sqlerrm not like '%Opening already initialized%' then raise;end if;end;
 -- Only within the rollback test, simulate the separately authorized switch.
 update bb_inventory_v2.control set enabled=true where singleton;
 p:=jsonb_build_object('movementType','CUSTOMER_BORROW_CLEAR','requestId','IV2-NEW-LOAN-RETURN','borrowId',loan,'batchId',batch,'activityDate',day,
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',2,'expiryParts',jsonb_build_array(jsonb_build_object('qty',2,'expiryDate',exp)))));
 r:=public.bb_flow_save(p);set constraints all immediate;set constraints all deferred;
 if (r->>'obligationBasisUsd')::numeric is distinct from loan_basis-round(loan_basis/3,6)
 or (r->>'inventoryCarryingValueUsd')::numeric is distinct from 6
 or (select sum(remaining_qty) from bb_inventory_v2.open_obligations where kind='BORROW')<>0 then raise exception 'Legacy loan return mismatch: %',r;end if;
 r:=public.bb_flow_save(jsonb_build_object('movementType','DAMAGE_EXCHANGE_RECEIVE','requestId','IV2-NEW-EX','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('exchangeItemId',ex,'qty',1,'replacementProductCode','IV2-B','expiryDate',exp))));
 set constraints all immediate;set constraints all deferred;
 if (select status from public.stock_damage_exchange_items where exchange_item_id=ex)<>'COMPLETED' or (select sum(remaining_qty) from bb_inventory_v2.open_obligations where kind='EXCHANGE')<>0 then raise exception 'Legacy exchange settlement mismatch: %',r;end if;
 select recovery_value-recovered_amount_usd into orig from public.stock_damage_recovery_items where recovery_item_id=rec;
 r:=public.bb_stock_damage_record_recovery_payment(jsonb_build_object('requestId','IV2-NEW-REC','recoveryItemId',rec,'paymentDate',day,'currency','USD','paymentAmount',orig,'exchangeRate',1,'paymentMethod','Cash'));
 if (r->>'carryingValueRemainingUsd')::numeric<>0 or (select count(*) from bb_inventory_v2.recovery_payment_link)<>1 or (select count(*) from public.stock_damage_recovery_payments)<>2 then raise exception 'Legacy recovery settlement mismatch: %',r;end if;
 r:=public.bb_batch_damage_pending(batch);
 if (r#>>'{items,0,expiryLots,0,qty}')::numeric is distinct from 1 then raise exception 'Opening held pending read mismatch: %',r;end if;
 p:=jsonb_build_object('movementType','STOCK_DAMAGE','damageSource','BATCH','damageEntry','reported','requestId','IV2-NEW-HELD','batchId',batch,'activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',1,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',exp)))));
 r:=public.bb_flow_save(p);set constraints all immediate;set constraints all deferred;
 if (select received_qty from public.bb_batch_damage_reports where report_id=held_id)<>1
 or not exists(select from bb_inventory_v2.lot where pool_key='D:HELD-OPEN' and scope_key='D:PP-01' and qty=1)
 then raise exception 'Opening held receipt mismatch: %',r;end if;
 p:=jsonb_build_object('movementType','DAMAGE_CLEAR','requestId','IV2-NEW-DMG','activityDate',day,'warehouseLocationCode','PP-01','clearanceType','EXCHANGE_FOR_GOOD_PRODUCTS','clientId','IV2-SUP',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',1,'expiryDate',exp)));
 r:=public.bb_flow_save(p);set constraints all immediate;set constraints all deferred;
 if (r->>'carryingValueUsd')::numeric<>2 or (select qty from bb_inventory_v2.pool where pool_key='D:OPENING')<>0 then raise exception 'Legacy warehouse damage clearance mismatch: %',r;end if;
 r:=public.bb_stock_damage_post_inventory_writeoff(jsonb_build_object('transactionId',writeoff_ref,'writeoffDate',day));
 if (select sum(remaining_qty) from bb_inventory_v2.open_obligations where kind='WRITEOFF')<>0
 or (select count(*) from bb_inventory_v2.writeoff_link)<>1 or (select count(*) from public.expenses)<>1 then raise exception 'Historical writeoff settlement mismatch: %',r;end if;
 perform bb_inventory_v2.assert_balanced();
 if (select sum(cogs_usd) from bb_inventory_v2.event)<>0 or exists(select from bb_inventory_v2.event where business_date<cut) then raise exception 'Opening rewrote historical COGS';end if;
end $$;
set constraints all immediate;
select 'PASS' result,(select count(*) from bb_inventory_v2.event) events,(select sum(qty) from bb_inventory_v2.pool) qty,(select sum(value_usd) from bb_inventory_v2.pool) value_usd;
rollback;
