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
insert into public.products(product_code,product_name,unit,price_usd,item_type,track_stock) values('IV2-SERVICE','Synthetic service','service',7,'SERVICE',false);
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
values('IV2-PIB','IV2-PO',2,'IV2-SUP','IV2-B','Replacement product',4,0,'bottle',3,12,12,3);
update public.purchases set subtotal=36,grand_total=36,payable=36 where purchase_id='IV2-PO';
insert into public.stock_damage_clearance_types(type_code,label) values('EXCHANGE_FOR_GOOD_PRODUCTS','Exchange'),('CLIENT_BUY_BACK','Return to Supplier');
select bb_inventory_v2.seed_opening(date_trunc('month',now() at time zone 'Asia/Phnom_Penh')::date,'EMPTY-STAGING-TEST','[]','[]');
update bb_inventory_v2.control set enabled=true where singleton;
do $$
declare day date:=(now() at time zone 'Asia/Phnom_Penh')::date; p jsonb;r jsonb;batch text;id bigint; n int;mid text;inv jsonb; detail jsonb; target text;
begin
 p:=jsonb_build_object('movementType','PURCHASE','requestId','IV2-PUR','relatedPurchaseNo','IV2-PO','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('purchaseItemId','IV2-PI','productCode','IV2-SKU','qty',12,'expiryDate',day+60),
 jsonb_build_object('purchaseItemId','IV2-PIB','productCode','IV2-B','qty',4,'expiryDate',day+70)));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 p:=jsonb_build_object('movementType','RECEIVE_FROM_CLIENT','requestId','IV2-FREE','clientId','IV2-SUP','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',3,'expiryParts',jsonb_build_array(jsonb_build_object('qty',3,'expiryDate',day+45)))));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 -- Revenue-only invoice must not create inventory or COGS.
 inv:=jsonb_build_object('invoiceId','IV2-SERV','invoiceNo','IV2-S001','invoiceDate',day,'customerId','IV2-CUST','customer','Synthetic customer','locationCode','PP-01','salespersonStaffId','IV2-ST','salesperson','Synthetic test','paymentMethod','Credit','currency','USD','exchangeRate',1);
 r:=public.bb_sales_save_invoice_bundle(inv||jsonb_build_object('items',jsonb_build_array(jsonb_build_object('lineId','IV2-SL','productCode','IV2-SERVICE','qty',2,'unitPrice',7))),null);
 set constraints all immediate;set constraints all deferred;
 if (select outstanding from public.invoices where invoice_id='IV2-SERV')<>14
 or exists(select from public.stock_activity where product_code='IV2-SERVICE')
 then raise exception 'Initial service revenue wrong: %',r;end if;
 detail:=public.bb_invoice_reversal_detail_by_id_v2('IV2-SERV');
 if not exists(select from jsonb_array_elements(detail->'items') x where x->>'lineId'='IV2-SL' and x->>'returnBasisReady'='true' and x->>'stockTracked'='false' and jsonb_array_length(x->'returnProducts')=0) then raise exception 'Service return detail wrong: %',detail;end if;
 p:=jsonb_build_object('invoiceId','IV2-SERV','invoiceNo','IV2-S001','returnDate',day,'returnType','Partial Reversal','reason','Test service credit','lines',jsonb_build_array(jsonb_build_object('lineId','IV2-SL','qty',1)));
 begin perform public.bb_invoice_reversal_save_by_id_v2(jsonb_set(p,'{lines,0,returnProducts}','[{"productCode":"IV2-SERVICE","qty":1}]',true));raise exception 'Service stock accepted';exception when others then if sqlerrm not like '%Revenue-only reversal cannot%' then raise;end if;end;
 r:=public.bb_invoice_reversal_save_by_id_v2(p);
 set constraints all immediate;set constraints all deferred;
 if (select outstanding from public.invoices where invoice_id='IV2-SERV')<>7
 or (select sum(qty) from public.sales_returns where invoice_id='IV2-SERV')<>1
 or exists(select from public.stock_activity where product_code='IV2-SERVICE') then raise exception 'Partial service reversal wrong: %',r;end if;
 r:=public.bb_invoice_reversal_save_by_id_v2(p||'{"returnType":"Full Reversal"}');
 set constraints all immediate;set constraints all deferred;
 if (select outstanding from public.invoices where invoice_id='IV2-SERV')<>0 then raise exception 'Full service reversal wrong: %',r;end if;
 -- A mixed product/service batch: close original and route actual returned
 -- SKU to another open assigned batch, while financial-only line has no route.
 p:=jsonb_build_object('movementType','BATCH_STOCK','requestId','IV2-CLOSED-B','activityDate',day,'warehouseLocationCode','PP-01','locationCode','PP-01','salesmanStaffId','IV2-ST','driverStaffId','IV2-DR','sellingDateFrom',day-1,'sellingDateTo',day+1,'expiryPlanVersion','1',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',2,'expiryParts',jsonb_build_array(jsonb_build_object('qty',2,'expiryDate',day+60)))));
 r:=public.bb_flow_save(p);batch:=r->>'batchId';
 set constraints all immediate;set constraints all deferred;
 r:=public.bb_flow_save(jsonb_set(p||'{"requestId":"IV2-TARGET-B"}','{items,0,qty}','1',true)||jsonb_build_object('items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',1,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',day+60))))));target:=r->>'batchId';
 set constraints all immediate;set constraints all deferred;
 inv:=inv||jsonb_build_object('invoiceId','IV2-MIXED','invoiceNo','IV2-S002','batchNumber',batch);
 r:=public.bb_sales_save_invoice_bundle(inv||jsonb_build_object('items',jsonb_build_array(jsonb_build_object('lineId','IV2-PROD','productCode','IV2-SKU','qty',2,'unitPrice',5),jsonb_build_object('lineId','IV2-SEM','productCode','IV2-SERVICE','qty',1,'unitPrice',7))),null);
 set constraints all immediate;set constraints all deferred;
 if (select outstanding from public.invoices where invoice_id='IV2-MIXED')<>17 or (select sum(cogs_usd) from bb_inventory_v2.event)<>3.2 then raise exception 'Mixed sale wrong: %',r;end if;
 r:=public.bb_stock_close_batch(jsonb_build_object('batchId',batch,'requestId','IV2-CLOSE','closedByStaffId','IV2-ST'));
 if (select upper(status) from public.stock_batches where batch_id=batch)<>'CLOSED' then raise exception 'Batch closure failed: %',r;end if;
 p:=jsonb_build_object('invoiceId','IV2-MIXED','invoiceNo','IV2-S002','returnDate',day,'returnType','Full Reversal','reason','Test closed batch mixed reversal','lines',jsonb_build_array(
 jsonb_build_object('lineId','IV2-PROD','qty',2,'destinations',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','destinationType','OPEN_BATCH','batchId',target))),
 jsonb_build_object('lineId','IV2-SEM','qty',1,'destinations','[]'::jsonb)));
 r:=public.bb_invoice_reversal_postclose_save_v1(p);
 set constraints all immediate;set constraints all deferred;
 if (select outstanding from public.invoices where invoice_id='IV2-MIXED')<>0
 or (select pending_qty_snapshot from public.stock_batch_items where batch_id=target and product_code='IV2-SKU')<>3
 or (select pending_qty_snapshot from public.stock_batch_items where batch_id=batch and product_code='IV2-SKU')<>0
 or (select upper(status) from public.stock_batches where batch_id=batch)<>'CLOSED'
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>0 or (select sum(value_usd) from bb_inventory_v2.pool)<>36 or (select sum(qty) from bb_inventory_v2.pool)<>19
 or exists(select from public.stock_activity where product_code='IV2-SERVICE')
 or not exists(select from public.bb_postclose_reversal_routes rr join public.sales_returns sr using(return_id) where sr.line_id='IV2-SEM' and rr.destinations='[]'::jsonb)
 then raise exception 'Closed mixed reversal failed: %',r;end if;
 perform bb_inventory_v2.assert_balanced();
end $$;
set constraints all immediate;
select 'PASS' as result,(select count(*) from bb_inventory_v2.event) events,(select sum(qty) from bb_inventory_v2.pool) qty,(select sum(value_usd) from bb_inventory_v2.pool) value_usd,(select sum(cogs_usd) from bb_inventory_v2.event) net_cogs,(select count(*) from public.sales_returns where product_code='IV2-SERVICE') service_returns;
rollback;
