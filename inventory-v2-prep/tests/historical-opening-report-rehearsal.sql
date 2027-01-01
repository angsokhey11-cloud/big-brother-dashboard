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
 day date:=(now() at time zone 'Asia/Phnom_Penh')::date; old date:=cut-1; exp date:=day+60; fp text; n bigint; before_open jsonb; after_open jsonb; histdoc jsonb; histfp text; prevcogs numeric; latecost numeric; monthreport jsonb; openingfp text; openingreport jsonb;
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
 p:=jsonb_build_object('movementType','DAMAGE_CLEAR','requestId','IV2-OLD-EX','activityDate',cut,'warehouseLocationCode','PP-01','clearanceType','EXCHANGE_FOR_GOOD_PRODUCTS','clientId','IV2-SUP',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',2,'expiryDate',exp)));
 r:=public.bb_flow_save(p);
 select exchange_item_id into strict ex from public.stock_damage_exchange_items where clearance_movement_id=r->>'movementId';
 r:=public.bb_flow_save(jsonb_build_object('movementType','DAMAGE_EXCHANGE_RECEIVE','requestId','IV2-OLD-EX-PART','activityDate',cut,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('exchangeItemId',ex,'qty',1,'replacementProductCode','IV2-B','expiryDate',exp))));
 p:=p||jsonb_build_object('requestId','IV2-OLD-REC','clearanceType','CLIENT_BUY_BACK','activityDate',old);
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
 
 -- A real supplier sample arrives after the boundary while V1 is running.
 r:=public.bb_flow_save(jsonb_build_object('movementType','RECEIVE_FROM_CLIENT','requestId','IV2-TRANSITION-FREE','clientId','IV2-SUP','activityDate',cut,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',2,'expiryParts',jsonb_build_array(jsonb_build_object('qty',2,'expiryDate',exp))))));
 set constraints all immediate; set constraints all deferred;
 -- Existing prior-month invoice must retain the original cost baseline.
 p:=jsonb_build_object('invoiceId','IV2-HIST-BASE','invoiceNo','IV2-HIST-1','invoiceDate',old,'customerId','IV2-CUST','customer','Synthetic customer','locationCode','PP-01','salespersonStaffId','IV2-ST','salesperson','Synthetic test','batchNumber',batch,'paymentMethod','Credit','currency','USD','exchangeRate',1,'items',jsonb_build_array(jsonb_build_object('lineId','IV2-HIST-LINE','productCode','IV2-SKU','qty',1,'unitPrice',5)));
 r:=public.bb_sales_save_invoice_bundle(p,null);
 set constraints all immediate;set constraints all deferred;
 pool:=jsonb_set(jsonb_set(pool,'{0,qty}','9'),'{0,value_usd}','22');
 lots:=jsonb_set(jsonb_set(lots,'{0,qty}','5'),'{1,qty}','4');
 begin
  perform bb_inventory_v2.seed_approved_opening(cut,'synthetic-opening',pool,lots,'[]',ob,dmg,held,'synthetic-approval');
  raise exception 'Unarchived transition accepted';
 exception when others then if sqlerrm not like '%missing or stale transition archive%' then raise;end if;end;
 select fingerprint,row_count into fp,n from bb_inventory_v2.transition_preview(cut);
 if n<>3 then raise exception 'Expected three transition rows, got %',n;end if;
 begin
  perform bb_inventory_v2.capture_transition(cut,'synthetic-opening',repeat('0',64));
  raise exception 'Stale fingerprint accepted';
 exception when others then if sqlerrm not like '%Transition changed%' then raise;end if;end;
 if bb_inventory_v2.capture_transition(cut,'synthetic-opening',fp)<>n then raise exception 'Archive capture mismatch';end if;
 if not bb_inventory_v2.transition_matches(cut,'synthetic-opening') then raise exception 'Archive verification failed';end if;
 select jsonb_agg(jsonb_build_object('original_sale_id','legacy:'||a.transaction_id,'product_code',a.product_code,'remaining_qty',a.qty,'remaining_value_usd',a.line_value,'source_ref','IV2-HIST-BASE')) into histdoc from public.stock_activity a join public.sales_stock_sync sy on sy.stock_movement_id=a.movement_id where sy.invoice_id='IV2-HIST-BASE' and a.movement_type='BATCH_SALE';
 select encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(x) order by x.method,x.report_date,x.location_code,x.product_code)::text,'[]'),'UTF8')),'hex') into histfp from bb_inventory_v2.historical_cogs_preview((cut-interval '1 month')::date,cut) x;
 perform bb_inventory_v2.capture_historical_cogs('synthetic-opening',(cut-interval '1 month')::date,cut,histfp);
 select encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(x) order by x.month_start,x.product_code)::text,'[]'),'UTF8')),'hex') into openingfp from bb_inventory_v2.historical_opening_preview((cut-interval '1 month')::date,cut) x;
 perform bb_inventory_v2.capture_historical_opening('synthetic-opening',(cut-interval '1 month')::date,cut,openingfp);
 select sum(cogs_usd) into prevcogs from bb_inventory_v2.historical_cogs_row where snapshot_ref='synthetic-opening' and method='monthly';
 r:=bb_inventory_v2.seed_approved_opening(cut,'synthetic-opening',pool,lots,histdoc,ob,dmg,held,'synthetic-approval');
 if r->>'enabled'<>'false' or exists(select from bb_inventory_v2.event) then raise exception 'Transition replayed business events';end if;
 perform bb_inventory_v2.prepare_historical_batch_policy('synthetic-opening','synthetic-late-sale-approval');
 update bb_inventory_v2.control set enabled=true where singleton;
 if not exists(select from bb_inventory_v2.month_beginning_stock(cut) m where m.product_code='IV2-SKU' and m.warehouse_qty=3 and m.batch_qty=4 and m.damage_qty=4)
 or not exists(select from bb_inventory_v2.month_beginning_stock(cut) m where m.product_code='IV2-B' and m.warehouse_qty=3)
 then raise exception 'Accounting month opening reconstruction wrong: %',(select jsonb_agg(m) from bb_inventory_v2.month_beginning_stock(cut) m);end if;
 select jsonb_agg(to_jsonb(m) order by m.product_code) into before_open from bb_inventory_v2.month_beginning_stock(cut) m;
 r:=public.bb_flow_save(jsonb_build_object('movementType','RECEIVE_FROM_CLIENT','requestId','IV2-NEW-FREE','clientId','IV2-SUP','activityDate',day,'warehouseLocationCode','PP-01',
 'items',jsonb_build_array(jsonb_build_object('productCode','IV2-SKU','qty',1,'expiryParts',jsonb_build_array(jsonb_build_object('qty',1,'expiryDate',exp))))));
 set constraints all immediate; set constraints all deferred;
 select jsonb_agg(to_jsonb(m) order by m.product_code) into after_open from bb_inventory_v2.month_beginning_stock(cut) m;
 if before_open is distinct from after_open then raise exception 'Same month V2 receipt changed the opening';end if;
 if (select sum(qty) from bb_inventory_v2.pool where product_code='IV2-SKU' and pool_key='GOOD')<>10 then raise exception 'Current quantity mismatch';end if;
 if has_function_privilege('authenticated','bb_inventory_v2.capture_transition(date,text,text)','execute') or has_table_privilege('authenticated','bb_inventory_v2.transition_legacy_row','select') then raise exception 'Private archive exposed';end if;
 
 -- Now post a genuinely late batch invoice using the real permission-checked
 -- public writer, not a synthetic canonical event.
 p:=p||jsonb_build_object('invoiceId','IV2-LATE-INV','invoiceNo','IV2-HIST-2','items',jsonb_build_array(jsonb_build_object('lineId','IV2-LATE-LINE','productCode','IV2-SKU','qty',1,'unitPrice',5)));
 r:=public.bb_sales_save_invoice_bundle(p,null);
 set constraints all immediate;set constraints all deferred;
 select sum(e.cogs_usd) into latecost from bb_inventory_v2.event e where e.business_date=old and e.kind='SALE';
 if latecost is null or latecost<=0 then raise exception 'Missing late-sale canonical cost';end if;
 if not exists(select from bb_inventory_v2.month_beginning_stock(cut) m where m.product_code='IV2-SKU' and m.batch_qty=3)
 or not exists(select from bb_inventory_v2.month_beginning_stock((cut+interval '2 months')::date) m where m.product_code='IV2-SKU' and m.batch_qty=3)
 then raise exception 'Late sale did not propagate to later openings';end if;
 monthreport:=public.bb_cogs_monthly_report(extract(year from old)::integer,extract(month from old)::integer);
 if (monthreport#>>'{totals,totalCOGSExactUSD}')::numeric is distinct from prevcogs+latecost then raise exception 'Historical COGS not preserved plus late sale: % expected %',monthreport,prevcogs+latecost;end if;
 if not exists(select from bb_inventory_v2.historical_cogs_row where method='monthly' and net_qty=1 and cogs_usd=prevcogs) then raise exception 'Archived historical COGS altered';end if;
 -- Future, non-batch pre-cutover, and explicitly locked dates stay blocked.
 begin
  perform public.bb_sales_save_invoice_bundle(p||jsonb_build_object('invoiceId','IV2-LATE-DIRECT','invoiceNo','IV2-HIST-3','batchNumber',null),null);raise exception 'Historical direct sale accepted';
 exception when others then if sqlerrm not like '%open accounting period%' then raise;end if;end;
 if exists(select from bb_inventory_v2.historical_opening_adjustment((cut-interval '1 month')::date))
 or not exists(select from bb_inventory_v2.historical_opening_adjustment(cut) where product_code='IV2-SKU' and batch_delta=-1 and good_value_delta_usd=-latecost)
 or not exists(select from bb_inventory_v2.month_beginning_stock((cut+interval '1 month')::date) m where m.product_code='IV2-SKU' and m.batch_qty=3)
 then raise exception 'Historical adjustment strict date or February opening mismatch';end if;
 openingreport:=public.bb_inventory_month_beginning_report(cut);
 if not exists(select from jsonb_array_elements(openingreport->'rows') x where x->>'product_code'='IV2-SKU' and (x->>'batch_qty')::numeric=3) then raise exception 'Public beginning report mismatch';end if;
 openingreport:=public.bb_inventory_month_beginning_report((cut-interval '1 month')::date);
 if openingreport->>'monthStart' is null then raise exception 'Historical month read failed';end if;
 if has_function_privilege('anon','public.bb_inventory_month_beginning_report(date)','execute') then raise exception 'Anonymous beginning report exposed';end if;
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000099',true);
 begin perform public.bb_inventory_month_beginning_report(cut);raise exception 'Unauthorized report accepted';exception when others then if sqlerrm not like '%Beginning stock report access denied%' then raise;end if;end;
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
 update bb_inventory_v2.control set locked_through=cut-1 where singleton;
 begin
  perform public.bb_sales_save_invoice_bundle(p||jsonb_build_object('invoiceId','IV2-LATE-LOCKED','invoiceNo','IV2-HIST-4'),null);raise exception 'Locked historical sale accepted';
 exception when others then if sqlerrm not like '%open accounting period%' then raise;end if;end;
 perform bb_inventory_v2.assert_balanced();
end $$;
rollback;
