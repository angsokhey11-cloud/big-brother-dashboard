\set ON_ERROR_STOP on
begin;
-- Use a synthetic cutover, not business data.
do $$
begin
 begin
  perform bb_inventory_v2.post('blocked','FREE_RECEIPT','SKU','2026-12-01','tester','test',1,null,'W:PP',null,null,0);
  raise exception 'DISABLED GATE FAILED';
 exception when others then if sqlerrm not like '%not activated%' then raise;end if;end;
end $$;
do $$
begin
 begin
 perform bb_inventory_v2.seed_opening('2026-12-01','INVALID_TEST','[{"product_code":"OPEN","pool_key":"GOOD","qty":6,"value_usd":3}]','[{"product_code":"OPEN","pool_key":"GOOD","scope_key":"W:PP","qty":5}]');
 raise exception 'INVALID OPENING ACCEPTED';
 exception when others then if sqlerrm not like '%quantity mismatch%' then raise;end if;end;
 perform bb_inventory_v2.seed_opening('2026-12-01','SYNTHETIC_ONLY',
 '[{"product_code":"OPEN","pool_key":"GOOD","qty":6,"value_usd":3}]',
 '[{"product_code":"OPEN","pool_key":"GOOD","scope_key":"W:PP","expiry_date":"2027-01-01","qty":2},{"product_code":"OPEN","pool_key":"GOOD","scope_key":"W:PP","expiry_date":"2027-02-01","qty":2},{"product_code":"OPEN","pool_key":"GOOD","scope_key":"W:PP","qty":2}]');
 if (select enabled from bb_inventory_v2.control) then raise exception 'Seed activated engine';end if;
 if (select array_agg(qty order by expiry_date nulls last) from bb_inventory_v2.plan_issue('OPEN','W:PP',5,'2026-12-01'))<>array[2,2,1]::numeric[] then raise exception 'FEFO allocation';end if;
 begin
 perform bb_inventory_v2.plan_issue('OPEN','W:PP',5,'2027-01-15');
 raise exception 'EXPIRED PLAN ACCEPTED';
 exception when others then if sqlerrm not like '%eligible expiry%' then raise;end if;end;
end $$;
update bb_inventory_v2.control set enabled=true;
do $$
declare r bb_inventory_v2.event%rowtype; v numeric; q numeric;
begin
 r:=bb_inventory_v2.post('p1','PURCHASE_RECEIPT','SKU','2026-12-01','tester','PO-1',100,null,'W:PP',null,'2027-01-31',100);
 r:=bb_inventory_v2.post('f1','FREE_RECEIPT','SKU','2026-12-01','tester','FREE-1',25,null,'W:PP',null,'2027-01-31',0);
 select qty,value_usd into q,v from bb_inventory_v2.pool where product_code='SKU' and pool_key='GOOD';
 if q<>125 or v<>100 then raise exception 'Free stock invented value';end if;
 r:=bb_inventory_v2.post('t1','TRANSFER','SKU','2026-12-01','tester','BATCH-1',50,'W:PP','B:1','2027-01-31','2027-01-31');
 if r.cogs_usd<>0 or r.value_usd<>40 then raise exception 'Transfer cost';end if;
 r:=bb_inventory_v2.post('e1','EXPIRY_ADJUST','SKU','2026-12-01','tester','Verified physical date',5,'B:1','B:1','2027-01-31','2027-02-01');
 if r.cogs_usd<>0 then raise exception 'Expiry affected cost';end if;
 r:=bb_inventory_v2.post('s1','SALE','SKU','2026-12-01','tester','INV-1',30,'B:1',null,'2027-01-31');
 if r.cogs_usd<>24 then raise exception 'Expected 24 COGS';end if;
 r:=bb_inventory_v2.post('s1','SALE','SKU','2026-12-01','tester','INV-1',30,'B:1',null,'2027-01-31');
 if r.cogs_usd<>24 or (select count(*) from bb_inventory_v2.event where event_id='s1')<>1 then raise exception 'Idempotency failure';end if;
 begin
  perform bb_inventory_v2.post('s1','SALE','SKU','2026-12-01','tester','INV-1',29,'B:1',null,'2027-01-31');
  raise exception 'DUPLICATE CONFLICT MISSED';
 exception when others then if sqlerrm not like '%reused%' then raise;end if;end;
 begin
  perform bb_inventory_v2.post('oversell','SALE','SKU','2026-12-01','tester','INV-fail',16,'B:1',null,'2027-01-31');
  raise exception 'OVERSALE MISSED';
 exception when others then if sqlerrm not like '%scope/expiry%' then raise;end if;end;
 r:=bb_inventory_v2.post('p2','PURCHASE_RECEIPT','SKU','2026-12-02','tester','PO-2',5,null,'W:PP',null,'2027-01-31',24);
 -- 100 qty / USD100 after sale and next purchase. Original sale reversal
 -- must restore $0.80, not the current $1.00.
 r:=bb_inventory_v2.post('r1','SALE_REVERSAL','SKU','2026-12-02','tester','RET-1',10,null,'W:PP',null,'2027-01-31',null,null,'s1');
 if r.cogs_usd<>-8 then raise exception 'Reversal not original cost';end if;
 r:=bb_inventory_v2.post('r2','SALE_REVERSAL','SKU','2026-12-02','tester','RET-2',20,null,'W:PP',null,'2027-01-31',null,null,'s1');
 if r.cogs_usd<>-16 then raise exception 'Reversal residual';end if;
 begin
  perform bb_inventory_v2.post('r3','SALE_REVERSAL','SKU','2026-12-02','tester','RET-3',1,null,'W:PP',null,'2027-01-31',null,null,'s1');
  raise exception 'OVER-REVERSAL MISSED';
 exception when others then if sqlerrm not like '%exceeds%' then raise;end if;end;
 r:=bb_inventory_v2.post('d1','DAMAGE','SKU','2026-12-02','tester','DAMAGE-1',3,'W:PP','D:PP','2027-01-31','2027-01-31');
 if r.cogs_usd<>0 or r.expense_usd<>0 then raise exception 'Premature expense';end if;
 v:=r.value_usd;
 r:=bb_inventory_v2.post('d2','DAMAGE_WRITE_OFF','SKU','2026-12-02','tester','CLEAR-1',3,'D:PP',null,'2027-01-31',null,null,'D:d1');
 if r.expense_usd<>v or r.cogs_usd<>0 then raise exception 'Damage expense cost';end if;
 r:=bb_inventory_v2.post('d3','DAMAGE','SKU','2026-12-02','tester','DAMAGE-2',2,'W:PP','D:PP','2027-01-31','2027-01-31');
 v:=r.value_usd;
 r:=bb_inventory_v2.post('d4','DAMAGE_RECOVER','SKU','2026-12-02','tester','EX-1',2,'D:PP','W:PP','2027-01-31','2027-02-28',null,'D:d3');
 if r.value_usd<>v then raise exception 'Damage recovery lost cost';end if;
 r:=bb_inventory_v2.post('a1','STAFF_ALLOWANCE','SKU','2026-12-02','tester','ALLOW-1',1,'W:PP',null,'2027-01-31');
 if r.expense_usd<>r.value_usd or r.cogs_usd<>0 then raise exception 'Allowance COGS classification';end if;
 -- Documented $0 acquisition is different from unknown/missing cost.
 r:=bb_inventory_v2.post('f2','FREE_RECEIPT','FREE-SKU','2026-12-02','tester','FREE-2',2,null,'W:PP',null,null,0);
 r:=bb_inventory_v2.post('f3','SALE','FREE-SKU','2026-12-02','tester','INV-2',1,'W:PP');
 if r.cogs_usd<>0 then raise exception 'Legitimate zero cost';end if;
 begin
  perform bb_inventory_v2.post('missing','PURCHASE_RECEIPT','SKU','2026-12-02','tester','PO-MISSING',2,null,'W:PP');
  raise exception 'MISSING COST ACCEPTED';
 exception when others then if sqlerrm not like '%acquisition cost%' then raise;end if;end;
 -- Exact residual when the last unit leaves.
 perform bb_inventory_v2.post('round1','PURCHASE_RECEIPT','ROUND','2026-12-02','tester','PO-ROUND',3,null,'W:PP',null,null,1);
 perform bb_inventory_v2.post('round2','SALE','ROUND','2026-12-02','tester','INV-ROUND',1,'W:PP');
 perform bb_inventory_v2.post('round3','SALE','ROUND','2026-12-02','tester','INV-ROUND',1,'W:PP');
 perform bb_inventory_v2.post('round4','SALE','ROUND','2026-12-02','tester','INV-ROUND',1,'W:PP');
 if (select value_usd from bb_inventory_v2.pool where product_code='ROUND')<>0 or (select sum(cogs_usd) from bb_inventory_v2.event where product_code='ROUND')<>1 then raise exception 'Lost rounding residual';end if;
 -- Legacy reversal basis is imported only from approved historical evidence.
 insert into bb_inventory_v2.legacy_sale_basis values('OLD-SALE','LEGACY',3,10,'approved-test-source');
 r:=bb_inventory_v2.post('oldret','SALE_REVERSAL','LEGACY','2026-12-02','tester','RET-OLD',1,null,'W:PP',null,null,null,null,'OLD-SALE');
 if r.cogs_usd<>-3.333333 then raise exception 'Legacy COGS reversal';end if;
 r:=bb_inventory_v2.post('oldret2','SALE_REVERSAL','LEGACY','2026-12-02','tester','RET-OLD2',2,null,'W:PP',null,null,null,null,'OLD-SALE');
 if r.cogs_usd<>-6.666667 then raise exception 'Legacy COGS exact residual';end if;
 if (select sum(cogs_usd) from bb_inventory_v2.cogs('2026-12-01','2026-12-03')) is distinct from
    (select (select sum(cogs_usd) from bb_inventory_v2.cogs('2026-12-01','2026-12-02'))+(select sum(cogs_usd) from bb_inventory_v2.cogs('2026-12-02','2026-12-03'))) then raise exception 'Daily/monthly COGS do not reconcile';end if;
 perform bb_inventory_v2.assert_balanced();
 begin
 update bb_inventory_v2.event set value_usd=0 where event_id='p1';
 raise exception 'HISTORY UPDATE ALLOWED';
 exception when others then if sqlerrm not like '%append-only%' then raise;end if;end;
 update bb_inventory_v2.control set locked_through='2026-12-01';
 begin
  perform bb_inventory_v2.post('closed','FREE_RECEIPT','SKU','2026-12-01','tester','CLOSED',1,null,'W:PP',null,null,0);
  raise exception 'CLOSED PERIOD ACCEPTED';
 exception when others then if sqlerrm not like '%period locked%' then raise;end if;end;
 if has_schema_privilege('authenticated','bb_inventory_v2','USAGE') or has_schema_privilege('anon','bb_inventory_v2','USAGE') then raise exception 'Private schema exposed';end if;
 raise notice 'PASS disabled gate, documented free receipt, moving average, transfer, expiry, original COGS reversal, duplicate protection, insufficient inventory, damage, allowance, rounding, legacy return, daily/monthly, period, permission, conservation';
end $$;
rollback;
