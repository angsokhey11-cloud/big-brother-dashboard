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


 begin
  r:=public.bb_flow_save(p);
  set constraints all immediate;
  if not (with locks as (select * from pg_locks where locktype='advisory' and granted and pid=pg_backend_pid() and database=(select oid from pg_database where datname=current_database())),
wanted as (select hashtextextended('bb-inv2-sku:IV2-SKU',0) sku,hashtext('bb_flow_post_v1')::bigint writer)
select exists(select 1 from locks l,wanted w where l.classid::bigint=((w.sku>>32)&4294967295) and l.objid::bigint=(w.sku&4294967295)) and 
 exists(select 1 from locks l,wanted w where l.classid::bigint=((w.writer>>32)&4294967295) and l.objid::bigint=(w.writer&4294967295))) then raise exception 'Receipt missing transaction locks';end if;
  raise exception 'Synthetic interruption' using errcode='P9001';
 exception when sqlstate 'P9001' then null;
 end;
 if exists(select from public.stock_activity) or exists(select from public.stock_movement_requests)
 or exists(select from bb_inventory_v2.event) or exists(select from bb_inventory_v2.pool)
 or exists(select from public.bb_flow_expiry) then raise exception 'Interrupted receipt left partial data';end if;
 perform set_config('lock_timeout','20s',true);
 r:=public.bb_flow_save(p);
 set constraints all immediate;
 if public.bb_flow_save(p)->>'duplicate' is distinct from 'true'
 or (select count(*) from bb_inventory_v2.event)<>1
 or (select count(*) from public.stock_activity)<>1
 or not exists(select from bb_inventory_v2.pool where qty=12 and value_usd=24)
 then raise exception 'Retry failed to post once';end if;
 perform bb_inventory_v2.assert_balanced();
end $$;
select 'PASS' result,(select count(*) from bb_inventory_v2.event) events;
rollback;
