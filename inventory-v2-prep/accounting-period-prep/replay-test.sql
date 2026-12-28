-- Run ONLY on explicitly selected empty Supabase rehearsal branch, in one
-- transaction including the period-policy/SQL replay definitions. Roll back.
do $$begin
 if exists(select from auth.users) or exists(select from public.stock_activity)
 or exists(select from public.products) or exists(select from bb_inventory_v2.event)
 or exists(select from bb_inventory_v2.pool)
 or not exists(select from bb_inventory_v2.control where singleton and not enabled and snapshot_ref is null)
 then raise exception 'Requires empty isolated rehearsal';end if;
end $$;
do $test$
declare
 op jsonb:='[{"product_code":"BARISTA","pool_key":"GOOD","qty":100,"value_usd":370}]';
 ol jsonb:='[{"product_code":"BARISTA","pool_key":"GOOD","scope_key":"W:PP","expiry_date":"2027-03-01","qty":40},{"product_code":"BARISTA","pool_key":"GOOD","scope_key":"B:DEC","expiry_date":"2027-03-01","qty":60}]';
 changes jsonb:='[{"event_id":"late-sale","kind":"SALE","product_code":"BARISTA","business_date":"2026-12-30","qty":10,"source_scope":"B:DEC","source_expiry":"2027-03-01","value_usd":37}]';
 events jsonb; old jsonb; revised jsonb; baseline_value numeric; cogs numeric; p jsonb;
begin
 perform bb_inventory_v2.seed_opening('2027-01-01','period-isolated-rehearsal',op,ol,'[]');
 update bb_inventory_v2.control set enabled=true where singleton;
 perform bb_inventory_v2.post('buy','PURCHASE_RECEIPT','BARISTA','2027-01-02','tester','PO',100,null,'W:PP',null,'2027-03-02',430);
 perform bb_inventory_v2.post('transfer','TRANSFER','BARISTA','2027-01-02','tester','batch',20,'W:PP','B:DEC','2027-03-01','2027-03-01');
 perform bb_inventory_v2.post('sell','SALE','BARISTA','2027-01-03','tester','invoice',20,'B:DEC',null,'2027-03-01');
 perform bb_inventory_v2.post('return','SALE_REVERSAL','BARISTA','2027-01-04','tester','return',5,null,'W:PP',null,'2027-03-01',null,null,'sell');
 perform bb_inventory_v2.post('expiry','EXPIRY_ADJUST','BARISTA','2027-01-05','tester','expiry',5,'W:PP','W:PP','2027-03-01','2027-03-03');
 select jsonb_agg(to_jsonb(e) order by posted_at,event_id) into events from bb_inventory_v2.event e;
 old:=bb_accounting_period.project_good('2027-01-01',op,ol,'[]','[]',events);
 if exists(select from bb_inventory_v2.event e where (old->'events'->e.event_id->>'value')::numeric is distinct from e.value_usd
  or (old->'events'->e.event_id->>'cogs')::numeric is distinct from e.cogs_usd) then raise exception 'Baseline event cost mismatch';end if;
 select value_usd into baseline_value from bb_inventory_v2.pool where product_code='BARISTA' and pool_key='GOOD';
 if baseline_value<>740 or (old->'closing'->'BARISTA'->>'value')::numeric<>baseline_value then raise exception 'Baseline inventory mismatch';end if;
 revised:=bb_accounting_period.project_good('2027-01-01',op,ol,'[]',changes,events);
 if (revised->'opening'->'BARISTA'->>'qty')::numeric<>90 or (revised->'opening'->'BARISTA'->>'value')::numeric<>333
 or (revised->'events'->'sell'->>'value')::numeric<>80.315789
 or (revised->'events'->'return'->>'value')::numeric<>20.078947
 or (revised->'closing'->'BARISTA'->>'qty')::numeric<>175
 or (revised->'closing'->'BARISTA'->>'value')::numeric<>702.763158
 then raise exception 'Late invoice replay mismatch: %',revised;end if;
 if (revised->'openingLots'->>jsonb_build_array('BARISTA','B:DEC','2027-03-01'::date)::text)::numeric<>50
 or (revised->'closingLots'->>jsonb_build_array('BARISTA','B:DEC','2027-03-01'::date)::text)::numeric<>50
 then raise exception 'Batch/expiry scope mismatch';end if;
 if (select value_usd from bb_inventory_v2.pool where product_code='BARISTA' and pool_key='GOOD')<>baseline_value
 or (select value_usd from bb_inventory_v2.event where event_id='sell')<>80 then raise exception 'Preview mutated original state';end if;
 -- Simulate a historical adjustment which conflicts with later available stock.
 begin
  perform bb_accounting_period.project_good('2027-01-01',op,ol,'[]',
   jsonb_set(jsonb_set(changes,'{0,qty}','61'),'{0,value_usd}','225.7'),events);
  raise exception 'MISSED unavailable historical lot';
 exception when others then if sqlerrm not like 'Historical opening lot/value insufficient%' then raise;end if;end;
 begin
  perform bb_accounting_period.project_good('2027-01-01',op,ol,'[]',changes||changes,events);
  raise exception 'MISSED duplicate historical change';
 exception when others then if sqlerrm not like 'Invalid or duplicate historical correction%' then raise;end if;end;
 begin
  perform bb_accounting_period.project_good('2027-01-01',op,ol,'[]',changes,
   jsonb_set(events,'{0,kind}','"SWAP_IN"'));
  raise exception 'MISSED complex dependency';
 exception when others then if sqlerrm not like 'Unsupported dependent valuation event%' then raise;end if;end;
end $test$;
select 'PASS: actual V2 baseline/revised opening and costs, expiry, return, failure paths, no mutation' as result;
