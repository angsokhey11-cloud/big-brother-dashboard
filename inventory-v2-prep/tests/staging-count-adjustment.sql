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
select auth.uid(),x,true,true,true,true from unnest(array['Stock Management','route.stock-keyin','invoice_generator','invoice_history','action.invoice-history-cancel','invoice_reversal','expenses','purchase_history','route.income-statement-report']) x;
insert into public.locations(location_code,location_name) values('PP-01','Synthetic warehouse'),('IV2-OTHER','Unauthorized location');
insert into public.app_user_location_access(user_id,location_code) values(auth.uid(),'PP-01');
insert into public.stock_cutover_state(state_id,ready,default_warehouse_location_code) values('MAIN',true,'PP-01');
insert into public.products(product_code,product_name,unit,price_usd) values('IV2-SKU','Synthetic product','bottle',5),('IV2-NEW','Synthetic new product','bottle',5);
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
declare day date:=(now() at time zone 'Asia/Phnom_Penh')::date; exp date:=day+60; p jsonb;r jsonb; rep jsonb; n integer;
begin
 perform public.bb_flow_save(jsonb_build_object('movementType','PURCHASE','requestId','IV2-PUR','relatedPurchaseNo','IV2-PO','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('purchaseItemId','IV2-PI','productCode','IV2-SKU','qty',12,'expiryDate',exp))));
 set constraints all immediate;set constraints all deferred;
 p:=jsonb_build_object('adjustmentType','COUNT','requestId','COUNT-GAIN','scope','W:PP-01','productCode','IV2-SKU','expiryDate',exp,'expectedQty',12,'countedQty',15,'reason','Synthetic count gain');
 r:=public.bb_stock_save_adjustment(p);
 set constraints all immediate;set constraints all deferred;
 if (r->>'valueDeltaUSD')::numeric<>6 or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and qty=15 and value_usd=30) then raise exception 'Count gain failed: %',r;end if;
 if public.bb_stock_save_adjustment(p)->>'duplicate' is distinct from 'true' then raise exception 'Count retry failed';end if;
 begin perform public.bb_stock_save_adjustment(p||'{"requestId":"COUNT-STALE"}');raise exception 'Stale count accepted';exception when others then if sqlerrm not like 'Recorded quantity changed%' then raise;end if;end;
 p:=p||'{"requestId":"COUNT-LOSS","expectedQty":15,"countedQty":11}';
 r:=public.bb_stock_save_adjustment(p);
 set constraints all immediate;set constraints all deferred;
 if (r->>'valueDeltaUSD')::numeric<>-8 or not exists(select from bb_inventory_v2.pool where product_code='IV2-SKU' and qty=11 and value_usd=22) then raise exception 'Count loss failed: %',r;end if;
 p:=p||'{"requestId":"COUNT-NEW","productCode":"IV2-NEW","expectedQty":0,"countedQty":2}';
 begin perform public.bb_stock_save_adjustment(p);raise exception 'Missing cost accepted';exception when others then if sqlerrm not like 'Approved USD unit cost%' then raise;end if;end;
 r:=public.bb_stock_save_adjustment(p||'{"approvedUnitCost":3.25,"costEvidence":"Synthetic supported cost"}');
 set constraints all immediate;set constraints all deferred;
 if (r->>'valueDeltaUSD')::numeric<>6.5 then raise exception 'Empty pool gain failed: %',r;end if;
 rep:=public.bb_report_income_statement(extract(year from day)::int,extract(month from day)::int);
 if (rep#>>'{inventoryAdjustmentSection,gainUSD}')::numeric is distinct from 12.5 or (rep#>>'{inventoryAdjustmentSection,lossUSD}')::numeric is distinct from 8
 or (rep#>>'{statement,inventoryAdjustmentNetUSD}')::numeric is distinct from 4.5 or (rep#>>'{statement,operatingProfitUSD}')::numeric is distinct from 4.5
 or (rep#>>'{statement,netIncomeUSD}')::numeric is distinct from 4.5 then raise exception 'Inventory adjustment report mismatch: %',rep;end if;
 if (select sum(cogs_usd) from bb_inventory_v2.event)<>0 or exists(select from public.expenses) or exists(select from public.payments) or (select count(*) from public.bb_audit_log where action='INVENTORY_COUNT_ADJUSTMENT')<>3 then raise exception 'Incorrect financial side effects';end if;
 begin perform public.bb_stock_save_adjustment(p||'{"requestId":"COUNT-BADLOC","scope":"W:IV2-OTHER"}');raise exception 'Unauthorized location accepted';exception when others then if sqlerrm not like 'Count adjustment requires authorized%' then raise;end if;end;
 update public.app_users set role='editor' where user_id=auth.uid();
 begin perform public.bb_stock_save_adjustment(p||'{"requestId":"COUNT-EDITOR"}');raise exception 'Editor count accepted';exception when others then if sqlerrm not like 'Admin count adjustment access required%' then raise;end if;end;
 perform bb_inventory_v2.assert_balanced();
end $$;
select 'PASS' result,(select sum(qty) from bb_inventory_v2.pool) qty,(select sum(value_usd) from bb_inventory_v2.pool) value_usd,(select count(*) from bb_inventory_v2.event where kind in ('COUNT_GAIN','COUNT_LOSS')) adjustments;
rollback;
