-- EMPTY isolated real-schema rehearsal only; never run on production.
-- Adapted from advanced-test.sql (which uses stub tables); all fixtures roll back.
begin;
do $$begin
 if exists(select from auth.users) or exists(select from public.stock_activity) or exists(select from public.invoices) or exists(select from public.products) or exists(select from bb_inventory_v2.event) or not exists(select from bb_inventory_v2.control where singleton and not enabled and snapshot_ref is null) then raise exception 'Requires empty isolated rehearsal';end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
insert into public.app_user_allowlist(email,role) values('iv2-advanced@example.invalid','admin');
insert into auth.users(id,email) values(auth.uid(),'iv2-advanced@example.invalid');
insert into public.products(product_code,product_name,unit,price_usd) select x,x,'bottle',5 from unnest(array['A','B','C','D']) x;
insert into public.product_groups(group_code,group_name) values('IV2-ADV','Synthetic same-cost group');
insert into public.product_group_mapping(product_code,group_code,use_group) select x,'IV2-ADV',true from unnest(array['A','B','C','D']) x;
update bb_inventory_v2.control set cutover='2026-12-01',snapshot_ref='ADVANCED_FIXTURE',enabled=true;
do $$
declare e bb_inventory_v2.event%rowtype; v numeric; q numeric; actor uuid:='00000000-0000-4000-8000-000000000001';
 outs jsonb:='[{"productCode":"A","qty":2,"expiryDate":"2027-01-01"},{"productCode":"B","qty":1,"expiryDate":"2027-02-01"}]';
 ins jsonb:='[{"productCode":"C","qty":1,"expiryDate":"2027-03-01"},{"productCode":"D","qty":2,"expiryDate":"2027-04-01"}]';
begin
 perform bb_inventory_v2.post('a','PURCHASE_RECEIPT','A','2026-12-01',actor::text,'p',3,null,'W:P',null,'2027-01-01',9);
 perform bb_inventory_v2.post('b','PURCHASE_RECEIPT','B','2026-12-01',actor::text,'p',1,null,'W:P',null,'2027-02-01',3);
 perform bb_inventory_v2.post('c','PURCHASE_RECEIPT','C','2026-12-01',actor::text,'p',1,null,'W:P',null,'2027-03-02',3);
 perform bb_inventory_v2.post('d','PURCHASE_RECEIPT','D','2026-12-01',actor::text,'p',1,null,'W:P',null,'2027-04-02',3);
 v:=bb_inventory_v2.post_swap('swap','2026-12-01',actor::text,'W:P',outs,ins);
 if v<>9 or (select sum(value_usd) from bb_inventory_v2.pool)<>18 then raise exception 'Swap value not conserved: %',v;end if;
 if bb_inventory_v2.post_swap('swap','2026-12-01',actor::text,'W:P',outs,ins)<>v then raise exception 'Swap retry';end if;
 begin
  perform bb_inventory_v2.post_swap('swap','2026-12-01',actor::text,'W:P',ins,outs);
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%ID reused%' then raise;end if;end;
 begin
  perform bb_inventory_v2.post_swap('bad','2026-12-01',actor::text,'W:P','[{"productCode":"A","qty":2,"expiryDate":"2027-01-01"}]','[{"productCode":"C","qty":2,"expiryDate":"2027-03-01"}]');
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%Insufficient%' then raise;end if;end;
 if (select qty from bb_inventory_v2.pool where product_code='A' and pool_key='GOOD')<>1 then raise exception 'Failed swap partially posted';end if;
 perform bb_inventory_v2.post('damage','DAMAGE','D','2026-12-01',actor::text,'d',2,'W:P','D:P','2027-04-01','2027-04-01');
 v:=bb_inventory_v2.open_damage_claim('claim','EXCHANGE','2026-12-01',actor::text,'D','D:P','D:damage','2027-04-01',2,'clear1');
 if v<>6 or (select sum(value_usd) from bb_inventory_v2.pool)+(select sum(remaining_value_usd) from bb_inventory_v2.open_obligations)<>18 then raise exception 'Claim value lost: %',v;end if;
 v:=bb_inventory_v2.receive_claim('rep1','claim','2026-12-02',actor::text,'F','W:P','2027-09-01',1);
 if v<>3 then raise exception 'First replacement basis';end if;
 v:=bb_inventory_v2.receive_claim('rep2','claim','2026-12-03',actor::text,'G','W:P','2027-10-01',1);
 if v<>3 or (select sum(value_usd) from bb_inventory_v2.pool)<>18 then raise exception 'Replacement residual';end if;
 begin
  perform bb_inventory_v2.receive_claim('rep3','claim','2026-12-03',actor::text,'F','W:P','2027-09-01',1);
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%exceeds remaining%' then raise;end if;end;
 -- Writeoff: value remains claim until one actual posted noncash expense.
 perform bb_inventory_v2.post('wd','DAMAGE','A','2026-12-02',actor::text,'d',1,'W:P','D:P','2027-01-01','2027-01-01');
 v:=bb_inventory_v2.open_damage_claim('wo-claim','WRITEOFF','2026-12-02',actor::text,'A','D:P','D:wd','2027-01-01',1,'clear2');
 if v<>3 then raise exception 'Writeoff basis';end if;
 insert into public.expenses(expense_id,expense_date,reference_no,category_name_snapshot,currency,exchange_rate,amount,amount_usd,paid_amount,balance,status) values('EXP','2026-12-03','WO','Inventory Write-Off','USD',1,2.99,2.99,0,0,'POSTED');
 insert into public.stock_damage_inventory_writeoffs(writeoff_id,clearance_transaction_id,clearance_movement_id,writeoff_date,product_code,writeoff_qty,writeoff_value,currency,status,expense_id) values('WO','clear2','clear2','2026-12-03','A',1,3.00,'USD','POSTED','EXP');
 begin
  perform bb_inventory_v2.verify_writeoff('WO','2026-12-03',actor);
  raise exception 'MISSED';
 exception when others then if sqlerrm not like '%expense mismatch%' then raise;end if;end;
 update public.expenses set amount=3.00,amount_usd=3.00 where expense_id='EXP';
 if bb_inventory_v2.verify_writeoff('WO','2026-12-03',actor)<>v then raise exception 'Writeoff value';end if;
 if bb_inventory_v2.verify_writeoff('WO','2026-12-03',actor)<>v or (select count(*) from public.expenses where reference_no='WO')<>1 then raise exception 'Duplicate writeoff';end if;
 if (select remaining_value_usd from bb_inventory_v2.open_obligations where obligation_id='wo-claim')<>0 then raise exception 'Writeoff obligation open';end if;
 -- Borrow at a documented acquisition basis; cost changed before return.
 perform bb_inventory_v2.open_borrow('borrow','2026-12-02',actor::text,'H','B:1','2027-01-01',4,8,'BR-1');
 perform bb_inventory_v2.post('h','PURCHASE_RECEIPT','H','2026-12-03',actor::text,'p',4,null,'B:1',null,'2027-01-01',16);
 v:=bb_inventory_v2.return_borrow('ret1','borrow','2026-12-03',actor::text,'B:1','2027-01-01',3);
 if v<>9 or (select difference_usd from bb_inventory_v2.obligation_settlement where document_id='ret1')<>3 then raise exception 'Borrow settlement variance';end if;
 v:=bb_inventory_v2.return_borrow('ret2','borrow','2026-12-03',actor::text,'B:1','2027-01-01',1);
 if v<>3 or (select remaining_qty from bb_inventory_v2.open_obligations where obligation_id='borrow')<>0 then raise exception 'Borrow obligation residual';end if;
 if exists(select 1 from bb_inventory_v2.event where cogs_usd<>0 or expense_usd<>0) then raise exception 'Advanced movement wrongly recognized sale/expense';end if;
 perform bb_inventory_v2.assert_balanced();
 if has_function_privilege('authenticated','bb_inventory_v2.post_swap(text,date,text,text,jsonb,jsonb)','EXECUTE') then raise exception 'Private function exposed';end if;
end $$;
rollback;
