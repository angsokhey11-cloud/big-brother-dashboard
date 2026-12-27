\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
-- Disabled reports retain actual legacy wrapper output, not simply zero COGS.
do $$declare d jsonb;begin
 d:=public.bb_cogs_daily_report('2026-12-20');
 if d->>'version'<>'DAILY-COGS-REPORT-V1' or (d#>>'{totals,dailyCOGSUSD}')::numeric<>11 then raise exception 'Legacy daily report changed';end if;
 d:=public.bb_cogs_monthly_report(2026,12);
 if d->>'version'<>'MONTHLY-COGS-REPORT-V2' or (d#>>'{totals,totalMonthlyCOGSUSD}')::numeric<>13 then raise exception 'Legacy monthly report changed';end if;
 d:=public.bb_report_income_statement(2026,12);
 if d?'stockSettlementSection' or (d#>>'{statement,netProfitUSD}')::numeric<>65 then raise exception 'Legacy income statement changed: %',d;end if;
end$$;
update bb_inventory_v2.control set cutover='2027-01-01',snapshot_ref='FINANCE_FIXTURE',enabled=true;
insert into public.products values('A','Loss Product','unit',true,true,'PRODUCT'),('B','Gain Product','unit',true,true,'PRODUCT'),('C','Sales Product','unit',true,true,'PRODUCT');
insert into public.locations values('P','Fixture warehouse',true);
do $$declare actor text:=auth.uid()::text; e bb_inventory_v2.event%rowtype; d jsonb; a jsonb; daily numeric; monthly numeric;
begin
 -- Same original loan, two dated return parts. The loss is $2.40, the gain
 -- on a different SKU is $1.00. Repeat must not introduce a second settlement.
 perform bb_inventory_v2.open_borrow('loan-a','2027-01-01',actor,'A','B:1','2027-04-01',4,8,'BR-A');
 perform bb_inventory_v2.post('purchase-a','PURCHASE_RECEIPT','A','2027-01-02',actor,'purchase',6,null,'B:1',null,'2027-04-01',18);
 perform bb_inventory_v2.return_borrow('return-a1','loan-a','2027-01-02',actor,'B:1','2027-04-01',2);
 perform bb_inventory_v2.return_borrow('return-a2','loan-a','2027-01-03',actor,'B:1','2027-04-01',2);
 perform bb_inventory_v2.return_borrow('return-a2','loan-a','2027-01-03',actor,'B:1','2027-04-01',2);
 perform bb_inventory_v2.open_borrow('loan-b','2027-01-01',actor,'B','B:1','2027-04-01',2,6,'BR-B');
 perform bb_inventory_v2.post('purchase-b','PURCHASE_RECEIPT','B','2027-01-02',actor,'purchase',2,null,'B:1',null,'2027-04-01',4);
 perform bb_inventory_v2.return_borrow('return-b','loan-b','2027-01-03',actor,'B:1','2027-04-01',2);
 -- Mark the fixture events as already linked by the authorized borrow adapter.
 insert into bb_inventory_v2.bridge_group
 select d.document_id,d.document_id,'CUSTOMER_BORROW_CLEAR',o.product_code,d.business_date,'P',auth.uid(),s.qty
 from bb_inventory_v2.obligation_settlement s join bb_inventory_v2.advanced_document d using(document_id)
 join bb_inventory_v2.obligation o using(obligation_id);
 insert into bb_inventory_v2.bridge_event select s.event_id,s.document_id from bb_inventory_v2.obligation_settlement s;
 -- Actual signed sale cost plus reversal, revenue fixed by sales fixture.
 perform bb_inventory_v2.post('purchase-c','PURCHASE_RECEIPT','C','2027-01-01',actor,'purchase',5,null,'W:P',null,'2027-04-01',10);
 e:=bb_inventory_v2.post('sale-c','SALE','C','2027-01-02',actor,'sale',3,'W:P',null,'2027-04-01');
 insert into bb_inventory_v2.bridge_group values('sale','sale','DIRECT_SALE','C','2027-01-02','P',auth.uid(),3);
 insert into bb_inventory_v2.bridge_event values(e.event_id,'sale');
 e:=bb_inventory_v2.post('sale-return','SALE_REVERSAL','C','2027-01-03',actor,'return',1,null,'W:P',null,'2027-04-01',null,null,'sale-c');
 insert into bb_inventory_v2.bridge_group values('sale-return','sale-return','DIRECT_SALE_RETURN','C','2027-01-03','P',auth.uid(),1);
 insert into bb_inventory_v2.bridge_event values(e.event_id,'sale-return');

 d:=public.bb_report_income_statement(2027,1);
 if (d#>>'{statement,stockSettlementGainUSD}')::numeric<>1 or (d#>>'{statement,stockSettlementLossUSD}')::numeric<>2.4
  or (d#>>'{statement,stockSettlementNetUSD}')::numeric<>-1.4 or (d#>>'{statement,cogsUSD}')::numeric<>4
  or (d#>>'{statement,grossProfitUSD}')::numeric<>91 or (d#>>'{statement,incomeAfterOperatingExpenseUSD}')::numeric<>81
  or (d#>>'{statement,operatingProfitUSD}')::numeric<>79.6 or (d#>>'{statement,netProfitUSD}')::numeric<>72.6
  or (d#>>'{statement,retainedEarningsUSD}')::numeric<>71.6 or jsonb_array_length(d#>'{stockSettlementSection,entries}')<>3
 then raise exception 'Incorrect Stock Settlement / financial report: %',d;end if;
 if (select count(*) from public.expenses)<>0 then raise exception 'Stock Settlement manufactured expenses';end if;
 perform bb_inventory_v2.correct_purchase_receipt('purchase-c','PI-C',15,'2027-01-03',auth.uid());
 d:=public.bb_report_income_statement(2027,1);
 if (d#>>'{statement,purchaseCostVarianceUSD}')::numeric<>2
  or (d#>>'{statement,cogsUSD}')::numeric<>4
  or (d#>>'{statement,netProfitUSD}')::numeric<>70.6
  or (d#>>'{purchaseCostVarianceSection,inventoryDeltaExactUSD}')::numeric<>3
 then raise exception 'Purchase variance not reflected in the actual income report: %',d;end if;
 if (public.bb_report_income_statement(2026,12)#>>'{statement,netProfitUSD}')::numeric<>65 then raise exception 'Prior-period restated';end if;
 a:=public.bb_cogs_monthly_report(2027,1);
 if a->>'inventoryCostVersion'<>'2' or (a#>>'{totals,totalMonthlyCOGSUSD}')::numeric<>4
  or a->'totals'?'zeroCostSoldQty' or (a#>>'{locations,0,products,0,saleAverageCostUSD}')::numeric<>2
 then raise exception 'V2 COGS contract incorrect: %',a;end if;
 select sum((j->>'dailyCOGSUSD')::numeric) into daily from jsonb_array_elements(a->'dailyTotals') j;
 monthly:=(a#>>'{totals,totalCOGSExactUSD}')::numeric;
 if daily<>monthly or monthly<>4 then raise exception 'Daily/monthly mismatch';end if;
 a:=public.bb_cogs_daily_report('2027-01-03');
 if (a#>>'{totals,dailyCOGSUSD}')::numeric<>-2 or (a#>'{locations,0,products,0,saleAverageCostUSD}')<>'null'::jsonb then raise exception 'Return-only day policy';end if;
 if (public.bb_report_income_statement(2027,2)#>>'{statement,stockSettlementNetUSD}')::numeric<>0 then raise exception 'Settlement leaked into next month';end if;
 -- Unlinked return must not silently disappear from the financial statement.
 begin
  perform bb_inventory_v2.open_borrow('bad-loan','2027-01-01',actor,'A','B:1','2027-04-01',1,2,'BAD');
  perform bb_inventory_v2.return_borrow('unlinked-return','bad-loan','2027-01-03',actor,'B:1','2027-04-01',1);
  perform public.bb_report_income_statement(2027,1);raise exception 'MISSED';
 exception when others then if sqlerrm not like '%settlement report blocked%' then raise;end if;end;
 if has_function_privilege('authenticated','bb_inventory_v2.stock_settlement_report(date,date)','EXECUTE')
   or has_function_privilege('anon','bb_inventory_v2.cogs_report_json(date,date,text)','EXECUTE') then raise exception 'Private finance read exposed';end if;
 perform bb_inventory_v2.assert_balanced();
end$$;
select set_config('bb.fixture.report_access','denied',true);
do $$begin
 begin perform public.bb_cogs_monthly_report(2027,1);raise exception 'MISSED';
 exception when others then if sqlerrm not like '%view access denied%' then raise;end if;end;
 begin perform public.bb_cogs_daily_report('2027-01-02');raise exception 'MISSED';
 exception when others then if sqlerrm not like '%view access denied%' then raise;end if;end;
end$$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $$begin
 begin perform public.bb_report_income_statement(2027,1);raise exception 'MISSED';
 exception when others then if sqlerrm not like '%access denied%' then raise;end if;end;
end$$;
rollback;
