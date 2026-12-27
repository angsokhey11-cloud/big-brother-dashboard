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
insert into public.staff(staff_id,staff_name,staff_code,department_code) values('IV2-ST','Synthetic test','IV2-ST','IV2-DEP'),('IV2-DR','Synthetic driver','IV2-DR','IV2-DEP');
insert into public.app_user_allowlist(email,role) values('iv2@example.invalid','admin');
insert into auth.users(id,email) values(auth.uid(),'iv2@example.invalid');
update public.app_users set staff_id='IV2-ST' where user_id=auth.uid();
insert into public.app_user_module_access(user_id,module_key,can_view,can_create,can_edit,can_approve)
select auth.uid(),x,true,true,true,true from unnest(array['Stock Management','route.stock-keyin','invoice_generator','invoice_history','action.invoice-history-cancel','invoice_reversal','expenses','purchase_history']) x;
insert into public.locations(location_code,location_name) values('PP-01','Synthetic warehouse'),('IV2-OTHER','Unauthorized location');
insert into public.app_user_location_access(user_id,location_code) values(auth.uid(),'PP-01');
insert into public.stock_cutover_state(state_id,ready,default_warehouse_location_code) values('MAIN',true,'PP-01');
insert into public.products(product_code,product_name,unit,price_usd) values('IV2-SKU','Synthetic product','bottle',5);
insert into public.clients(client_id,client_code,client_name) values('IV2-SUP','IV2-SUP','Synthetic supplier');
insert into public.client_products(client_product_id,client_id,product_code) values('IV2-MAP','IV2-SUP','IV2-SKU');
insert into public.customers(customer_id,customer_name,active,location_code) values('IV2-CUST','Synthetic customer',true,'PP-01');
insert into public.purchases(purchase_id,purchase_date,client_id,client_name_snapshot,subtotal,grand_total,payable,status,client_invoice_number)
values('IV2-PO',(now() at time zone 'Asia/Phnom_Penh')::date,'IV2-SUP','Synthetic supplier',24,24,24,'Active','IV2-SUP-1');
insert into public.purchase_items(purchase_item_id,purchase_id,line_no,client_id,product_code,product_name_snapshot,qty,promotion_qty,unit_snapshot,unit_price,amount,inventory_cost_amount,effective_unit_cost)
values('IV2-PI','IV2-PO',1,'IV2-SUP','IV2-SKU','Synthetic product',10,2,'bottle',2.4,24,24,2);
select bb_inventory_v2.seed_opening(date_trunc('month',now() at time zone 'Asia/Phnom_Penh')::date,'EMPTY-STAGING-TEST','[]','[]');
update bb_inventory_v2.control set enabled=true where singleton;
do $$
declare day date:=(now() at time zone 'Asia/Phnom_Penh')::date; p jsonb; r jsonb; n int; batch text; loan_id text; trx text;
begin
 p:=jsonb_build_object('movementType','PURCHASE','requestId','IV2-PUR','relatedPurchaseNo','IV2-PO','activityDate',day,'warehouseLocationCode','PP-01',
  'items',jsonb_build_array(jsonb_build_object('purchaseItemId','IV2-PI','productCode','IV2-SKU','qty',12,'expiryDate',day+60)));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 if r->>'success' is distinct from 'true' or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=12 and value_usd=24)
 then raise exception 'Purchase receipt failed: %',r;end if;
 if public.bb_flow_save(p)->>'duplicate' is distinct from 'true' then raise exception 'Purchase retry failed';end if;
 p:=jsonb_build_object('movementType','RECEIVE_FROM_CLIENT','requestId','IV2-FREE','clientId','IV2-SUP','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',3,'expiryParts',jsonb_build_array(jsonb_build_object('qty',3,'expiryDate',day+45)))));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 if r->>'success' is distinct from 'true' or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=15 and value_usd=24)
 then raise exception 'Free receipt failed: %',r;end if;
 -- Exact FEFO, 3 x 1.6 carrying value, no separate cost choice.
 p:=jsonb_build_object('invoiceId','IV2-INV','invoiceNo','IV2-001','invoiceDate',day,'customerId','IV2-CUST','customer','Synthetic customer','locationCode','PP-01','salespersonStaffId','IV2-ST','salesperson','Synthetic test','paymentMethod','Credit','currency','USD','exchangeRate',1,'items',jsonb_build_array(jsonb_build_object('lineId','IV2-LINE','productCode','IV2-SKU','qty',3,'unitPrice',5)));
 r:=public.bb_sales_save_invoice_bundle(p,null);
 set constraints all immediate;set constraints all deferred;
 if r->>'success' is distinct from 'true' or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=12 and value_usd=19.2)
 or (select coalesce(sum(cogs_usd),0) from bb_inventory_v2.event where product_code='IV2-SKU')<>4.8
 or (select coalesce(sum(qty),0) from bb_inventory_v2.lot where product_code='IV2-SKU' and expiry_key=day+45)<>0
 then raise exception 'Invoice or FEFO failed: %',r;end if;
 -- End-to-end expiry correction, preserving another date and accounting.
 p:=jsonb_build_object('adjustmentType','EXPIRY','requestId','IV2-EXP','scope','W:PP-01','productCode','IV2-SKU','fromExpiry',day+60,'toExpiry',day+65,'qty',2,'reason','Synthetic printed date correction');
 r:=public.bb_stock_save_adjustment(p);
 if r->>'success' is distinct from 'true' or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=12 and value_usd=19.2)
 or not exists(select from bb_inventory_v2.lot where product_code='IV2-SKU' and expiry_key=day+65 and qty=2)
 or not exists(select from bb_inventory_v2.lot where product_code='IV2-SKU' and expiry_key=day+60 and qty=10)
 or public.bb_stock_save_adjustment(p)->>'duplicate' is distinct from 'true'
 then raise exception 'Expiry correction failed: %',r;end if;
 -- Receive a later purchase at a higher unit cost; reductions restore
 -- original sale cost, while increases take current moving average.
 insert into public.purchases(purchase_id,purchase_date,client_id,subtotal,grand_total,payable,status) values('IV2-PO2',day,'IV2-SUP',12,12,12,'Active');
 insert into public.purchase_items(purchase_item_id,purchase_id,line_no,client_id,product_code,qty,unit_price,amount,inventory_cost_amount,effective_unit_cost)
 values('IV2-PI2','IV2-PO2',1,'IV2-SUP','IV2-SKU',3,4,12,12,4);
 r:=public.bb_flow_save(jsonb_build_object('movementType','PURCHASE','requestId','IV2-PUR2','relatedPurchaseNo','IV2-PO2','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('purchaseItemId','IV2-PI2','productCode','IV2-SKU','qty',3,'expiryDate',day+70))));
 set constraints all immediate;set constraints all deferred;
 p:='{"invoiceId":"IV2-INV","invoiceNo":"IV2-001","customerId":"IV2-CUST","paymentMethod":"Credit","locationCode":"PP-01","items":[{"lineId":"IV2-LINE","qty":2,"unitPrice":5}]}';
 r:=public.bb_sales_history_update_invoice(p);
 set constraints all immediate;set constraints all deferred;
 if not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=16 and value_usd=32.8)
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>3.2 or (select outstanding from public.invoices where invoice_id='IV2-INV')<>10
 then raise exception 'Original-cost reduction failed: %',r;end if;
 r:=public.bb_sales_history_update_invoice(jsonb_set(p,'{items,0,qty}','4'));
 set constraints all immediate;set constraints all deferred;
 if not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=14 and value_usd=28.7)
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>7.3 or (select outstanding from public.invoices where invoice_id='IV2-INV')<>20
 then raise exception 'Current-average increase failed: %',r;end if;
 select count(*) into n from bb_inventory_v2.event;
 begin
  perform public.bb_sales_history_update_invoice(jsonb_set(p,'{items,0,qty}','100'));
  raise exception 'Oversell was accepted';
 exception when others then if sqlerrm not like 'Insufficient%' then raise;end if;end;
 if (select count(*) from bb_inventory_v2.event)<>n or (select qty from public.invoice_lines where line_id='IV2-LINE')<>4 then raise exception 'Oversell changed history';end if;
 r:=public.bb_sales_history_cancel_preview_v1('IV2-INV');
 if r->>'eligibleForReview' is distinct from 'true' then raise exception 'Same-day cancel preview failed: %',r;end if;
 r:=public.bb_sales_history_cancel_invoice_v1('IV2-INV',r->>'previewToken','IV2-001','Synthetic same-day cancellation');
 set constraints all immediate;set constraints all deferred;
 if exists(select from public.invoices where invoice_id='IV2-INV') or not exists(select from private.bb_invoice_cancellations_v1 where invoice_id='IV2-INV')
 or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=18 and value_usd=36)
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>0 then raise exception 'Same-day edited cancellation failed: %',r;end if;
 -- Issue and return physical stock; neither operation generates COGS.
 p:=jsonb_build_object('movementType','BATCH_STOCK','requestId','IV2-BATCH-ISSUE','activityDate',day,'warehouseLocationCode','PP-01','locationCode','PP-01','salesmanStaffId','IV2-ST','driverStaffId','IV2-DR','sellingDateFrom',day-1,'sellingDateTo',day+1,'expiryPlanVersion','1',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',6,'expiryParts',jsonb_build_array(jsonb_build_object('qty',3,'expiryDate',day+45),jsonb_build_object('qty',3,'expiryDate',day+60)))));
 r:=public.bb_flow_save(p); batch:=r->>'batchId';
 set constraints all immediate;set constraints all deferred;
 if batch is null or (select sum(qty) from bb_inventory_v2.lot where scope_key='B:'||batch)<>6
 or (select pending_qty_snapshot from public.stock_batch_items where batch_id=batch and product_code='IV2-SKU')<>6 then raise exception 'Batch issue failed: %',r;end if;
 p:=jsonb_build_object('invoiceId','IV2-BINV','invoiceNo','IV2-002','invoiceDate',day,'customerId','IV2-CUST','customer','Synthetic customer','locationCode','PP-01','salespersonStaffId','IV2-ST','salesperson','Synthetic test','batchNumber',batch,'paymentMethod','Credit','currency','USD','exchangeRate',1,'items',jsonb_build_array(jsonb_build_object('lineId','IV2-BLINE','productCode','IV2-SKU','qty',2,'unitPrice',5)));
 r:=public.bb_sales_save_invoice_bundle(p,null);
 set constraints all immediate;set constraints all deferred;
 if (select pending_qty_snapshot from public.stock_batch_items where batch_id=batch and product_code='IV2-SKU')<>4
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>4 then raise exception 'Batch sale failed: %',r;end if;
 p:='{"invoiceId":"IV2-BINV","invoiceNo":"IV2-002","customerId":"IV2-CUST","paymentMethod":"Credit","locationCode":"PP-01","items":[{"lineId":"IV2-BLINE","qty":1,"unitPrice":5}]}';
 r:=public.bb_sales_history_update_invoice(p);
 set constraints all immediate;set constraints all deferred;
 if (select pending_qty_snapshot from public.stock_batch_items where batch_id=batch and product_code='IV2-SKU')<>5
 or (select sold_qty_snapshot from public.stock_batch_items where batch_id=batch and product_code='IV2-SKU')<>1
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>2 then raise exception 'Batch edit reduction failed: %',r;end if;
 r:=public.bb_sales_history_update_invoice(jsonb_set(p,'{items,0,qty}','3'));
 set constraints all immediate;set constraints all deferred;
 if (select pending_qty_snapshot from public.stock_batch_items where batch_id=batch and product_code='IV2-SKU')<>3
 or (select sold_qty_snapshot from public.stock_batch_items where batch_id=batch and product_code='IV2-SKU')<>3
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>6 then raise exception 'Batch edit increase failed: %',r;end if;
 p:=jsonb_build_object('movementType','BACK_SALE','requestId','IV2-BACK','activityDate',day,'batchId',batch,'warehouseLocationCode','PP-01','expiryPlanVersion','1',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',2,'expiryParts',jsonb_build_array(jsonb_build_object('qty',2,'expiryDate',day+60)))));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 if (select pending_qty_snapshot from public.stock_batch_items where batch_id=batch and product_code='IV2-SKU')<>1
 or (select sum(qty) from bb_inventory_v2.lot where scope_key='B:'||batch)<>1
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>6
 or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=15 and value_usd=30)
 then raise exception 'Back Sale changed cost or wrong counters: %',r;end if;
 -- An existing older invoice must be reversed on the actual return date.
 if extract(day from day)>1 then
  p:=jsonb_build_object('invoiceId','IV2-OLD','invoiceNo','IV2-003','invoiceDate',day-1,'customerId','IV2-CUST','customer','Synthetic customer','locationCode','PP-01','salespersonStaffId','IV2-ST','salesperson','Synthetic test','paymentMethod','Credit','currency','USD','exchangeRate',1,'items',jsonb_build_array(jsonb_build_object('lineId','IV2-OLD-LINE','productCode','IV2-SKU','qty',2,'unitPrice',5)));
  r:=public.bb_sales_save_invoice_bundle(p,null);
  set constraints all immediate;set constraints all deferred;
  r:=public.bb_sales_history_cancel_preview_v1('IV2-OLD');
  if r->>'eligibleForReview' is distinct from 'false' or (r->'blockers')::text not like '%dated invoice reversal%' then raise exception 'Historical cancellation not blocked: %',r;end if;
  begin
   perform public.bb_sales_history_cancel_invoice_v1('IV2-OLD',r->>'previewToken','IV2-003','Synthetic old invoice');
   raise exception 'Historical cancellation was accepted';
  exception when others then if sqlerrm not like 'Historical invoice requires%' then raise;end if;end;
  r:=public.bb_invoice_reversal_save_by_id_v2(jsonb_build_object('invoiceId','IV2-OLD','invoiceNo','IV2-003','returnType','Full Reversal','returnDate',day,'reason','Synthetic dated return','lines',jsonb_build_array(jsonb_build_object('lineId','IV2-OLD-LINE','qty',2,'stockAllocations','[]'::jsonb))));
  set constraints all immediate;set constraints all deferred;
  if not exists(select from public.invoices where invoice_id='IV2-OLD')
  or not exists(select from bb_inventory_v2.event where kind='SALE_REVERSAL' and business_date=day and product_code='IV2-SKU' and qty=2)
  or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=15 and value_usd=30)
  then raise exception 'Historical dated reversal failed: %',r;end if;
  r:=public.bb_cogs_daily_report(day-1);
  if (r#>>'{totals,totalCOGSExactUSD}')::numeric is distinct from 4 then raise exception 'Older sale COGS not preserved: %',r;end if;
 end if;
 r:=public.bb_cogs_daily_report(day);
 if (r#>>'{totals,totalCOGSExactUSD}')::numeric is distinct from (case when extract(day from day)>1 then 2 else 6 end) then raise exception 'Daily report differs from signed events: %',r;end if;
 r:=public.bb_cogs_monthly_report(extract(year from day)::int,extract(month from day)::int);
 if (r#>>'{totals,totalCOGSExactUSD}')::numeric is distinct from 6 then raise exception 'Monthly report differs from sum of days: %',r;end if;
 -- Reprice the first receipt after net consumption. Historical sale
 -- postings remain unchanged; remaining attributable cost stays in stock.
 r:=public.bb_purchase_edit_costs('IV2-PO','{"items":[{"purchaseItemId":"IV2-PI","unitPrice":3}],"discount":0}');
 if not exists(select from bb_inventory_v2.purchase_cost_adjustment where purchase_item_id='IV2-PI' and inventory_delta_usd=5 and variance_usd=1)
 or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=15 and value_usd=35)
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>6
 or (select line_value from public.stock_activity where purchase_item_id='IV2-PI')<>24
 then raise exception 'Purchase repricing failed: %',r;end if;
 r:=public.bb_report_income_statement(extract(year from day)::int,extract(month from day)::int);
 if (r#>>'{statement,purchaseCostVarianceUSD}')::numeric is distinct from 1 or (r#>>'{statement,cogsUSD}')::numeric is distinct from 6
 then raise exception 'Income report purchase variance failed: %',r;end if;
 -- Stock Loan enters at current average and is returned with no sale COGS.
 p:=jsonb_build_object('movementType','CUSTOMER_BORROW','requestId','IV2-LOAN','batchId',batch,'customerId','IV2-CUST','activityDate',day,
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',3,'expiryParts',jsonb_build_array(jsonb_build_object('qty',3,'expiryDate',day+80)))));
 r:=public.bb_flow_save(p); loan_id:=r->>'borrowId';
 set constraints all immediate;set constraints all deferred;
 if loan_id is null or (r->>'inventoryCarryingValueUsd')::numeric is distinct from 7
 or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=18 and value_usd=42)
 then raise exception 'Stock Loan failed: %',r;end if;
 insert into public.purchases(purchase_id,purchase_date,client_id,subtotal,grand_total,payable,status) values('IV2-PO3',day,'IV2-SUP',12,12,12,'Active');
 insert into public.purchase_items(purchase_item_id,purchase_id,line_no,client_id,product_code,qty,unit_price,amount,inventory_cost_amount,effective_unit_cost)
 values('IV2-PI3','IV2-PO3',1,'IV2-SUP','IV2-SKU',2,6,12,12,6);
 r:=public.bb_flow_save(jsonb_build_object('movementType','PURCHASE','requestId','IV2-PUR3','relatedPurchaseNo','IV2-PO3','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('purchaseItemId','IV2-PI3','productCode','IV2-SKU','qty',2,'expiryDate',day+90))));
 set constraints all immediate;set constraints all deferred;
 p:=jsonb_build_object('movementType','CUSTOMER_BORROW_CLEAR','requestId','IV2-LOAN-RETURN','borrowId',loan_id,'batchId',batch,'activityDate',day,
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',3,'expiryParts',jsonb_build_array(jsonb_build_object('qty',3,'expiryDate',day+80)))));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 if (r->>'inventoryCarryingValueUsd')::numeric is distinct from 8.1 or (r->>'obligationBasisUsd')::numeric is distinct from 7
 or (r->>'settlementDifferenceUsd')::numeric is distinct from 1.1
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>6 or (select sum(remaining_qty) from bb_inventory_v2.open_obligations where kind='BORROW')<>0
 or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=17 and value_usd=45.9)
 then raise exception 'Stock Loan Return failed: %',r;end if;
 r:=public.bb_report_income_statement(extract(year from day)::int,extract(month from day)::int);
 if (r#>>'{statement,stockSettlementNetUSD}')::numeric is distinct from -1.1 or (r#>>'{statement,purchaseCostVarianceUSD}')::numeric is distinct from 1
 or (r#>>'{statement,cogsUSD}')::numeric is distinct from 6 then raise exception 'Stock Settlement income report failed: %',r;end if;
 -- Damage custody preserves carrying value until authorized write-off.
 insert into public.stock_damage_clearance_types(type_code,label) values('DEDUCT_AS_COST','Deduct as Cost');
 insert into public.expense_categories(expense_category_id,category_name,expense_type) values('IV2-IWO','Inventory Write-Off','OPERATING EXPENSE'),('IV2-SA','Staff Allowance','OPERATING EXPENSE');
 p:=jsonb_build_object('movementType','STOCK_DAMAGE','damageSource','WAREHOUSE','requestId','IV2-DMG','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',2,'expiryParts',jsonb_build_array(jsonb_build_object('qty',2,'expiryDate',day+60)))));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 if not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=15 and value_usd=40.5)
 or (select sum(value_usd) from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key like 'D:%')<>5.4
 or exists(select from public.expenses) then raise exception 'Warehouse Damage classification failed: %',r;end if;
 p:=jsonb_build_object('movementType','DAMAGE_CLEAR','requestId','IV2-DMG-CLEAR','activityDate',day,'locationCode','PP-01','warehouseLocationCode','PP-01','clearanceType','DEDUCT_AS_COST',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',1,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',day+60)))));
 r:=public.bb_flow_save(p);trx:=r->'lines'->0->>'transactionId';
 set constraints all immediate;set constraints all deferred;
 if (r->>'carryingValueUsd')::numeric is distinct from 2.7 or (select sum(remaining_value_usd) from bb_inventory_v2.open_obligations where kind='WRITEOFF')<>2.7 then raise exception 'Damage clearance basis failed: %',r;end if;
 r:=public.bb_stock_damage_post_inventory_writeoff(jsonb_build_object('transactionId',trx,'writeoffDate',day));
 if (r->>'writeoffValue')::numeric is distinct from 2.7 or (select count(*) from public.expenses)<>1 or (select sum(amount_usd) from public.expenses)<>2.7 then raise exception 'Write-off expense failed: %',r;end if;
 p:=jsonb_build_object('movementType','STAFF_ALLOWANCE','requestId','IV2-ALLOW','activityDate',day,'warehouseLocationCode','PP-01','staffId','IV2-ST',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',1,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',day+60)))));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 if (select count(*) from public.expenses)<>2 or (select sum(amount_usd) from public.expenses)<>5.4
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>6
 or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD' and qty=14 and value_usd=37.8)
 or (select count(*) from bb_inventory_v2.allowance_expense)<>1 then raise exception 'Allowance cost/expense classification failed: %',r;end if;
 -- Missing location permission and unauthenticated caller remain blocked.
 select count(*) into n from bb_inventory_v2.event;
 begin
  perform public.bb_flow_save(p||jsonb_build_object('requestId','IV2-DENIED','warehouseLocationCode','IV2-OTHER','locationCode','IV2-OTHER'));
  raise exception 'Unauthorized location accepted';
 exception when others then if lower(sqlerrm) not like '%location access denied%' then raise;end if;end;
 if exists(select from pg_namespace where nspname='bb_inventory_v2' and has_schema_privilege('authenticated',oid,'USAGE'))
 or exists(select from pg_proc fn join pg_namespace ns on ns.oid=fn.pronamespace where ns.nspname='bb_inventory_v2' and has_function_privilege('authenticated',fn.oid,'EXECUTE'))
 then raise exception 'Private inventory write privileges exposed';end if;
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
 begin
  perform public.bb_flow_save(p||'{"requestId":"IV2-NOUSER"}');
  raise exception 'Unknown user accepted';
 exception when others then if lower(sqlerrm) not like '%access denied%' then raise;end if;end;
 begin
  perform public.bb_cogs_daily_report(day);
  raise exception 'Unknown report user accepted';
 exception when others then if lower(sqlerrm) not like '%access denied%' then raise;end if;end;
 if (select count(*) from bb_inventory_v2.event)<>n then raise exception 'Denied write changed inventory';end if;
 perform bb_inventory_v2.assert_balanced();
end $$;
set constraints all immediate;
select 'PASS' as result, (select count(*) from bb_inventory_v2.event) events, (select qty from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD') qty, (select value_usd from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD') value_usd;
rollback;
