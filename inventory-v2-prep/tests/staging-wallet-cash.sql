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
select auth.uid(),x,true,true,true,true from unnest(array['Stock Management','route.stock-keyin','invoice_generator','invoice_history','action.invoice-history-cancel','invoice_reversal','expenses','purchase_history','accounts_receivable']) x;
insert into public.app_user_allowlist(email,role) values('iv2-editor@example.invalid','editor');
insert into auth.users(id,email) values('00000000-0000-4000-8000-000000000003','iv2-editor@example.invalid');
insert into public.app_user_module_access(user_id,module_key,can_view,can_create,can_edit,can_approve)
select '00000000-0000-4000-8000-000000000003',x,true,true,true,false from unnest(array['accounts_receivable','invoice_generator']) x;
insert into public.locations(location_code,location_name) values('PP-01','Synthetic warehouse'),('IV2-OTHER','Unauthorized location');
insert into public.app_user_location_access(user_id,location_code) values(auth.uid(),'PP-01'),('00000000-0000-4000-8000-000000000003','PP-01');
insert into public.stock_cutover_state(state_id,ready,default_warehouse_location_code) values('MAIN',true,'PP-01');
insert into public.products(product_code,product_name,unit,price_usd) values('IV2-SKU','Synthetic product','bottle',5);
insert into public.clients(client_id,client_code,client_name) values('IV2-SUP','IV2-SUP','Synthetic supplier');
insert into public.client_products(client_product_id,client_id,product_code) values('IV2-MAP','IV2-SUP','IV2-SKU');
insert into public.customers(customer_id,customer_name,active,location_code) values('IV2-CUST','Synthetic customer',true,'PP-01'),('IV2-OUTLET','Synthetic group outlet',true,'PP-01');
insert into public.purchases(purchase_id,purchase_date,client_id,client_name_snapshot,subtotal,grand_total,payable,status,client_invoice_number)
values('IV2-PO',(now() at time zone 'Asia/Phnom_Penh')::date,'IV2-SUP','Synthetic supplier',24,24,24,'Active','IV2-SUP-1');
insert into public.purchase_items(purchase_item_id,purchase_id,line_no,client_id,product_code,product_name_snapshot,qty,promotion_qty,unit_snapshot,unit_price,amount,inventory_cost_amount,effective_unit_cost)
values('IV2-PI','IV2-PO',1,'IV2-SUP','IV2-SKU','Synthetic product',10,2,'bottle',2.4,24,24,2);
select bb_inventory_v2.seed_opening(date_trunc('month',now() at time zone 'Asia/Phnom_Penh')::date,'EMPTY-STAGING-TEST','[]','[]');
update bb_inventory_v2.control set enabled=true where singleton;
do $$
declare day date:=(now() at time zone 'Asia/Phnom_Penh')::date; p jsonb; inv jsonb; r jsonb; plan jsonb; group_id uuid; n bigint;
begin
 p:=jsonb_build_object('movementType','PURCHASE','requestId','IV2-PUR','relatedPurchaseNo','IV2-PO','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('purchaseItemId','IV2-PI','productCode','IV2-SKU','qty',12,'expiryDate',day+60)));
 perform public.bb_flow_save(p);
 set constraints all immediate;set constraints all deferred;
 inv:=jsonb_build_object('invoiceId','IV2-USD','invoiceNo','IV2-001','invoiceDate',day,'customerId','IV2-CUST','customer','Synthetic customer','locationCode','PP-01','salespersonStaffId','IV2-ST','salesperson','Synthetic test','paymentMethod','Credit','currency','USD','exchangeRate',1,'items',jsonb_build_array(jsonb_build_object('lineId','IV2-L1','productCode','IV2-SKU','qty',2,'unitPrice',5)));
 perform public.bb_sales_save_invoice_bundle(inv,null);
 set constraints all immediate;set constraints all deferred;
 p:=inv||jsonb_build_object('invoiceId','IV2-KHR','invoiceNo','IV2-002','customerId','IV2-OUTLET','customer','Synthetic group outlet','currency','KHR','exchangeRate',4000,'items',jsonb_build_array(jsonb_build_object('lineId','IV2-L2','productCode','IV2-SKU','qty',1,'unitPrice',20000)));
 perform public.bb_sales_save_invoice_bundle(p,null);
 set constraints all immediate;set constraints all deferred;
 if (select outstanding from public.invoices where invoice_id='IV2-USD')<>10 or (select outstanding from public.invoices where invoice_id='IV2-KHR')<>20000
 or not exists(select from bb_inventory_v2.pool where qty=9 and value_usd=18 and pool_key='GOOD') then raise exception 'Dual currency issue mismatch';end if;
 select count(*) into n from bb_inventory_v2.event;
 group_id:=(public.bb_wallet_admin('{"op":"save","name":"Synthetic group","members":["IV2-CUST","IV2-OUTLET"]}') ->>'gid')::uuid;
 insert into public.bb_verified_bank_transactions(transaction_id,customer_id,amount,currency,invoice_currency,approved_exchange_rate,received_date,created_by,bank_name)
 values('IV2-BANK','IV2-CUST',60000,'KHR','KHR',1,day,auth.uid(),'ABA');
 perform public.bb_wallet_admin(jsonb_build_object('op','share','tid','IV2-BANK','customer','IV2-CUST','gid',group_id));
 -- Ordinary assigned editor may use the bank wallet but never manage it.
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',true);
 if public.bb_is_admin() then raise exception 'Expected ordinary editor';end if;
 begin
  perform public.bb_wallet_admin('{"op":"list"}');
  raise exception 'Editor accessed wallet administration';
 exception when others then if sqlerrm<>'Admin required' then raise;end if;end;
 p:=jsonb_build_object('tid','IV2-BANK','rate',4000,'date',day,'ids',jsonb_build_array('IV2-USD','IV2-KHR'));
 plan:=public.bb_wallet_fifo(p);
 if (plan->>'remaining')::numeric<>0 or jsonb_array_length(plan->'lines')<>2 then raise exception 'Wallet plan mismatch: %',plan;end if;
 r:=public.bb_wallet_fifo(p||jsonb_build_object('confirm',plan));
 set constraints all immediate;set constraints all deferred;
 if (select count(*) from public.payments where transaction_id='IV2-BANK')<>2
 or exists(select 1 from public.invoices where outstanding<>0)
 or (select remaining_amount from public.bb_bank_balance_snapshot where transaction_id='IV2-BANK') is distinct from 0
 or (select count(*) from bb_inventory_v2.event)<>n or (select sum(cogs_usd) from bb_inventory_v2.event)<>6
 or not exists(select from bb_inventory_v2.pool where qty=9 and value_usd=18 and pool_key='GOOD')
 then raise exception 'Group wallet settlement altered inventory or wrong cash: %',r;end if;
 begin
  perform public.bb_wallet_fifo(p||jsonb_build_object('confirm',plan));
  raise exception 'Spent wallet replay accepted';
 exception when others then if sqlerrm not like 'Shared balance unavailable%' then raise;end if;end;
 p:=inv||jsonb_build_object('invoiceId','IV2-CASH','invoiceNo','IV2-003','paymentMethod','Cash','items',jsonb_build_array(jsonb_build_object('lineId','IV2-L3','productCode','IV2-SKU','qty',1,'unitPrice',5)));
 begin
  perform public.bb_sales_save_invoice_bundle(p||'{"locationCode":"IV2-OTHER"}','{"amount":5}');
  raise exception 'Unassigned invoice location accepted';
 exception when others then if sqlerrm not like '%location access denied%' then raise;end if;end;
 r:=public.bb_sales_save_invoice_bundle(p,'{"amount":5,"note":"Synthetic paid invoice"}');
 set constraints all immediate;set constraints all deferred;
 if (select outstanding from public.invoices where invoice_id='IV2-CASH')<>0
 or (select count(*) from public.payments where invoice_id='IV2-CASH' and payment_method='Cash' and amount=5)<>1
 or not exists(select from bb_inventory_v2.pool where qty=8 and value_usd=16 and pool_key='GOOD')
 or (select sum(cogs_usd) from bb_inventory_v2.event)<>8 then raise exception 'Cash bundle mismatch: %',r;end if;
 begin
  perform public.bb_sales_save_invoice_bundle(p||jsonb_build_object('invoiceId','IV2-EXCESS','invoiceNo','IV2-004','items',jsonb_build_array(jsonb_build_object('lineId','IV2-L4','productCode','IV2-SKU','qty',99,'unitPrice',5))),'{"amount":495}');
  set constraints all immediate;
  raise exception 'Oversold paid invoice accepted';
 exception when others then if sqlerrm not like 'Insufficient%' then raise;end if;end;
 if exists(select from public.invoices where invoice_id='IV2-EXCESS') or exists(select from public.payments where invoice_id='IV2-EXCESS')
 or (select count(*) from public.payments)<>3 or (select sum(cogs_usd) from bb_inventory_v2.event)<>8 then raise exception 'Failed cash invoice left residual accounting';end if;
 perform bb_inventory_v2.assert_balanced();
end $$;
select 'PASS' result,(select count(*) from public.payments) payments,(select qty from bb_inventory_v2.pool where pool_key='GOOD') qty,(select value_usd from bb_inventory_v2.pool where pool_key='GOOD') value_usd,(select sum(cogs_usd) from bb_inventory_v2.event) cogs_usd;
rollback;
