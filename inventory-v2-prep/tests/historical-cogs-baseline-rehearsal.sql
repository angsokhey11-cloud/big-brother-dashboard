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
 ex bigint;rec bigint;held_id bigint;writeoff_ref text;held jsonb;old_events bigint;loan_basis numeric;dmg_qty numeric;orig numeric;fp text;doc jsonb;first_month date:=(cut-interval '1 month')::date;
begin
 p:=jsonb_build_object('movementType','PURCHASE','requestId','IV2-OLD-PUR','relatedPurchaseNo','IV2-PO','activityDate',old,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('purchaseItemId','IV2-PI','productCode','IV2-SKU','qty',12,'expiryDate',exp),
 jsonb_build_object('purchaseItemId','IV2-PIB','productCode','IV2-B','qty',4,'expiryDate',exp)));
 r:=public.bb_flow_save(p);
 
 p:=jsonb_build_object('invoiceId','IV2-BASE-INV','invoiceNo','IV2-BASE-001','invoiceDate',old,'customerId','IV2-CUST','customer','Synthetic customer','locationCode','PP-01','salespersonStaffId','IV2-ST','salesperson','Synthetic test','paymentMethod','Credit','currency','USD','exchangeRate',1,'items',jsonb_build_array(jsonb_build_object('lineId','IV2-BASE-LINE','productCode','IV2-SKU','qty',3,'unitPrice',5)));
 r:=public.bb_sales_save_invoice_bundle(p,null);
 set constraints all immediate; set constraints all deferred;
 select fingerprint into fp from bb_inventory_v2.transition_preview(cut);
 if bb_inventory_v2.capture_transition(cut,'historical-fixture',fp)<>0 then raise exception 'Unexpected same-month rows';end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.method,x.report_date,x.location_code,x.product_code),'[]') into doc from bb_inventory_v2.historical_cogs_preview(first_month,cut) x;
 fp:=encode(sha256(convert_to(doc::text,'UTF8')),'hex');
 begin
  perform bb_inventory_v2.capture_historical_cogs('historical-fixture',first_month,cut,repeat('0',64));
  raise exception 'Historical COGS stale fingerprint accepted';
 exception when others then if sqlerrm not like '%Historical COGS fingerprint changed%' then raise;end if;end;
 if bb_inventory_v2.capture_historical_cogs('historical-fixture',first_month,cut,fp)<>3 then raise exception 'Expected both legacy calculation methods and monthly daily breakdown';end if;
 if not exists(select from bb_inventory_v2.historical_cogs_row where method='daily' and report_date=old and net_qty=3 and cogs_usd=6)
 or not exists(select from bb_inventory_v2.historical_cogs_row where method='monthly' and report_date=first_month and net_qty=3 and cogs_usd=6)
 then raise exception 'Baseline differs from original booked costs: %',doc;end if;
 if exists(select from bb_inventory_v2.event) or exists(select from bb_inventory_v2.pool) then raise exception 'Historical baseline mutated stock';end if;
 if has_function_privilege('authenticated','bb_inventory_v2.capture_historical_cogs(text,date,date,text)','execute') or has_table_privilege('authenticated','bb_inventory_v2.historical_cogs_row','select') then raise exception 'Private COGS baseline exposed';end if;
end $$;
rollback;
