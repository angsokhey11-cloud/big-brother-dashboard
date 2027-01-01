-- Run only on the empty isolated rehearsal database. No production target.
begin;
do $$
declare a record; actor text:='synthetic'; ref text:='month-beginning-test';
begin
 if exists(select from auth.users) or exists(select from public.stock_activity) or exists(select from public.products)
 or exists(select from bb_inventory_v2.event) or exists(select from bb_inventory_v2.pool)
 or not exists(select from bb_inventory_v2.control where singleton and not enabled and snapshot_ref is null)
 then raise exception 'Requires an empty isolated rehearsal';end if;
 perform bb_inventory_v2.seed_opening('2026-12-01',ref,
 '[{"product_code":"MONTH-SKU","pool_key":"GOOD","qty":1000,"value_usd":4000},{"product_code":"MONTH-SKU","pool_key":"D:OPEN","qty":20,"value_usd":80}]',
 '[{"product_code":"MONTH-SKU","pool_key":"GOOD","scope_key":"W:PP","qty":800},{"product_code":"MONTH-SKU","pool_key":"GOOD","scope_key":"B:OLD","qty":200},{"product_code":"MONTH-SKU","pool_key":"D:OPEN","scope_key":"D:PP","qty":20}]');
 update bb_inventory_v2.control set enabled=true where singleton;
 select * into strict a from bb_inventory_v2.month_beginning_stock('2027-01-01') where product_code='MONTH-SKU';
 if (a.warehouse_qty,a.batch_qty,a.damage_qty,a.total_value_usd) is distinct from (800::numeric,200::numeric,20::numeric,4080::numeric) then raise exception 'Opening incorrect: %',a;end if;
 perform bb_inventory_v2.post('jan-sale','SALE','MONTH-SKU','2027-01-01',actor,ref,20,'B:OLD');
 perform bb_inventory_v2.post('jan-free','FREE_RECEIPT','MONTH-SKU','2027-01-01',actor,ref,10,null,'W:PP',null,null,0);
 perform bb_inventory_v2.post('jan-transfer','TRANSFER','MONTH-SKU','2027-01-02',actor,ref,10,'W:PP','B:OLD');
 select * into strict a from bb_inventory_v2.month_beginning_stock('2027-01-01') where product_code='MONTH-SKU';
 if (a.warehouse_qty,a.batch_qty,a.damage_qty,a.total_value_usd) is distinct from (800::numeric,200::numeric,20::numeric,4080::numeric) then raise exception 'Same-month changed opening: %',a;end if;
 perform bb_inventory_v2.post('late-dec-sale','SALE','MONTH-SKU','2026-12-31',actor,ref,50,'B:OLD');
 select * into strict a from bb_inventory_v2.month_beginning_stock('2027-01-01') where product_code='MONTH-SKU';
 if a.warehouse_qty<>800 or a.batch_qty<>150 or a.damage_qty<>20
 or a.total_value_usd<>4080-(select value_usd from bb_inventory_v2.event where event_id='late-dec-sale') then raise exception 'Backdated sale failed: %',a;end if;
 if (select count(*) from bb_inventory_v2.event where event_id='late-dec-sale' and business_date='2026-12-31')<>1 then raise exception 'Incorrect date';end if;
 -- Purchase correction is valued on the correction accounting date, not receipt creation.
 perform bb_inventory_v2.post('dec-receipt','PURCHASE_RECEIPT','COST-SKU','2026-12-30',actor,ref,10,null,'W:PP',null,null,20);
 perform bb_inventory_v2.correct_purchase_receipt('dec-receipt','line',30,'2027-01-01','00000000-0000-4000-8000-000000000001');
 select * into strict a from bb_inventory_v2.month_beginning_stock('2027-01-01') where product_code='COST-SKU';
 if a.warehouse_qty<>10 or a.total_value_usd<>20 then raise exception 'Correction on January 1 changed opening: %',a;end if;
 select * into strict a from bb_inventory_v2.month_beginning_stock('2027-02-01') where product_code='COST-SKU';
 if a.total_value_usd<>30 then raise exception 'Correction not carried forward';end if;
 if has_function_privilege('authenticated','bb_inventory_v2.month_beginning_stock(date)','EXECUTE') or has_function_privilege('anon','bb_inventory_v2.month_beginning_stock(date)','EXECUTE') then raise exception 'Private function exposed';end if;
 begin
 perform bb_inventory_v2.month_beginning_stock('2027-01-02');raise exception 'Invalid date accepted';
 exception when others then if sqlerrm not like 'Beginning stock requires%' then raise;end if;end;
 perform bb_inventory_v2.assert_balanced();
end $$;
select 'PASS' result, (select count(*) from bb_inventory_v2.event) events, (select count(*) from bb_inventory_v2.month_beginning_stock('2027-01-01')) opening_skus;
rollback;