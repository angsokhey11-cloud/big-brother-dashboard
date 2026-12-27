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
do $$
declare day date:=date_trunc('month',now() at time zone 'Asia/Phnom_Penh')::date-1; p jsonb;r jsonb;batch text;id bigint; n int;mid text;inv jsonb; detail jsonb;
begin
 p:=jsonb_build_object('movementType','PURCHASE','requestId','IV2-PUR','relatedPurchaseNo','IV2-PO','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('purchaseItemId','IV2-PI','productCode','IV2-SKU','qty',12,'expiryDate',day+60),
 jsonb_build_object('purchaseItemId','IV2-PIB','productCode','IV2-B','qty',4,'expiryDate',day+70)));
 r:=public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 inv:=jsonb_build_object('invoiceId','IV2-DIRECT','invoiceNo','IV2-101','invoiceDate',day,'customerId','IV2-CUST','customer','Synthetic customer','locationCode','PP-01','salespersonStaffId','IV2-ST','salesperson','Synthetic test','paymentMethod','Credit','currency','USD','exchangeRate',1);
 r:=public.bb_sales_save_invoice_bundle(inv||jsonb_build_object('items',jsonb_build_array(jsonb_build_object('lineId','IV2-DLINE','productCode','IV2-SKU','qty',5,'unitPrice',5))),null);
 set constraints all immediate;set constraints all deferred;
 -- Historical approved original basis of USD 10 differs from the new average.
 select jsonb_agg(jsonb_build_object('original_sale_id','legacy:'||transaction_id,'product_code',product_code,'remaining_qty',qty,'remaining_value_usd',qty*2,'source_ref','TEST-HISTORY')) into detail
 from public.stock_activity where movement_type='DIRECT_SALE';
 perform bb_inventory_v2.seed_approved_opening(day+1,'TEST-LEGACY',
 '[{"product_code":"IV2-SKU","pool_key":"GOOD","qty":7,"value_usd":21},{"product_code":"IV2-B","pool_key":"GOOD","qty":4,"value_usd":12}]',
 jsonb_build_array(jsonb_build_object('product_code','IV2-SKU','pool_key','GOOD','scope_key','W:PP-01','expiry_date',day+60,'qty',7),
 jsonb_build_object('product_code','IV2-B','pool_key','GOOD','scope_key','W:PP-01','expiry_date',day+70,'qty',4)),detail,'[]','[]','[]','TEST');
 update bb_inventory_v2.control set enabled=true where singleton;
 p:=jsonb_build_object('invoiceId','IV2-DIRECT','invoiceNo','IV2-101','returnDate',day+1,'returnType','Partial Reversal','reason','Legacy partial','lines',jsonb_build_array(jsonb_build_object('lineId','IV2-DLINE','qty',2)));
 r:=public.bb_invoice_reversal_save_by_id_v2(p);
 set constraints all immediate;set constraints all deferred;
 if (select sum(cogs_usd) from bb_inventory_v2.event) is distinct from -4 then raise exception 'Legacy partial cost wrong';end if;
 r:=public.bb_invoice_reversal_save_by_id_v2(jsonb_set(p||'{"returnType":"Full Reversal"}','{lines,0,qty}','3'));
 set constraints all immediate;
 if (select sum(cogs_usd) from bb_inventory_v2.event) is distinct from -10
 or (select sum(value_usd) from bb_inventory_v2.pool) is distinct from 43
 or (select outstanding from public.invoices where invoice_id='IV2-DIRECT') is distinct from 0
 or exists(select from bb_inventory_v2.event where business_date<=day)
 then raise exception 'Legacy full reversal failed';end if;
 perform bb_inventory_v2.assert_balanced();
end $$;
select 'PASS' result,sum(cogs_usd) cogs from bb_inventory_v2.event;
rollback;
