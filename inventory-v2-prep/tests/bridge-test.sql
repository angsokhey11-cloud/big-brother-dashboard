\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
-- Prove disabled bridge leaves the legacy database behavior unchanged.
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,movement_id,movement_type)
values('old-unhandled','2026-12-20','SKU',1,'P','old','OTHER_LEGACY');
set constraints all immediate;
do $$begin
 if exists(select from bb_inventory_v2.bridge_row) then raise exception 'Disabled bridge wrote a row';end if;
 if (select sum(cogs_usd) from bb_inventory_v2.report_cogs('2026-12-01','2027-01-01','month'))<>13 then raise exception 'Historical periodic COGS lost';end if;
end$$;
set constraints all deferred;
-- Pre-cutover sale with an approved remaining reversal basis (not generated
-- by this test's post-cutover code).
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,from_location_code,movement_id,movement_type,from_bucket,to_bucket,client_request_id)
values('legacy-sale','2026-12-20','SKU',2,'P','P','old-sale','DIRECT_SALE','WAREHOUSE_GOOD','EXTERNAL','INVOICE:old-line');
insert into public.sales_stock_sync values('old-invoice','old-sale');
insert into public.invoice_lines values('old-line','old-invoice');
set constraints all immediate;
set constraints all deferred;
select bb_inventory_v2.seed_opening('2027-01-01','VERIFIED_FIXTURE',
 '[{"product_code":"SKU","pool_key":"GOOD","qty":2,"value_usd":2}]',
 '[{"product_code":"SKU","pool_key":"GOOD","scope_key":"B:X","qty":2}]',
 '[{"original_sale_id":"legacy:legacy-sale","product_code":"SKU","remaining_qty":2,"remaining_value_usd":3,"source_ref":"verified-test"}]');
update bb_inventory_v2.control set enabled=true;
-- Purchase is priced by the authorized legacy purchase receipt, including
-- promotion/discount. 10 units/$20. Free receipt adds 2 with zero value.
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket,purchase_item_id,expiry_date,line_value)
values('buy','2027-01-01','SKU',10,'P','P','purchase','PURCHASE','EXTERNAL','WAREHOUSE_GOOD','purchase-item','2027-03-01',20);
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket,line_value)
values('free','2027-01-01','SKU',2,'P','P','free-receipt','RECEIVE_FROM_CLIENT','EXTERNAL','WAREHOUSE_ZERO_COST',0);
-- This matches the timing of bb_flow_save: expiry inserted after movement.
insert into public.bb_flow_expiry values('free-req',1,'free-receipt','SKU',null,'W:P','2027-04-01',2,auth.uid(),null);
set constraints all immediate;
do $$begin
 if (select qty from bb_inventory_v2.pool where product_code='SKU' and pool_key='GOOD')<>14
 or (select value_usd from bb_inventory_v2.pool where product_code='SKU' and pool_key='GOOD')<>22 then raise exception 'Receipt value or quantity mismatch';end if;
end$$;
set constraints all deferred;
-- Production separates the same SKU into two bucket rows; the new adapter
-- consumes the single combined date plan just once.
insert into public.stock_activity(transaction_id,batch_id,activity_date,product_code,qty,location_code,from_location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket,source_entity_type,source_id)
values('batch-p','A','2027-01-02','SKU',4,'SELL','P','SELL','batch','BATCH_STOCK','WAREHOUSE_GOOD','BATCH_PENDING','BATCH','A'),
 ('batch-z','A','2027-01-02','SKU',2,'SELL','P','SELL','batch','BATCH_STOCK','WAREHOUSE_ZERO_COST','BATCH_ZERO_COST','BATCH','A');
insert into public.bb_flow_expiry values('batch-req',1,'batch','SKU','W:P','B:A','2027-03-01',4,auth.uid(),null),
 ('batch-req',2,'batch','SKU','W:P','B:A','2027-04-01',2,auth.uid(),null);
-- Same-bucket transfer to another batch; source_id is sending batch.
insert into public.stock_activity(transaction_id,batch_id,activity_date,product_code,qty,location_code,from_location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket,source_entity_type,source_id)
values('transfer','B','2027-01-02','SKU',2,'SELL2','SELL','SELL2','transfer','BATCH_TRANSFER','BATCH_PENDING','BATCH_PENDING','BATCH_TRANSFER','A');
insert into public.bb_flow_expiry values('transfer-req',1,'transfer','SKU','B:A','B:B','2027-03-01',2,auth.uid(),null);
-- Back Sale manual date: unknown-out + verified date-in, no value change.
insert into public.stock_activity(transaction_id,batch_id,activity_date,product_code,qty,location_code,from_location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket,source_entity_type,source_id)
values('back','X','2027-01-02','SKU',2,'P','SELL','P','back','BACK_SALE','BATCH_PENDING','WAREHOUSE_GOOD','BATCH','X');
insert into public.bb_flow_expiry values('back-req',1,'back','SKU','B:X',null,null,2,auth.uid(),null),
 ('back-req',2,'back','SKU',null,'W:P','2027-05-01',2,auth.uid(),null);
set constraints all immediate;
do $$begin
 if (select sum(qty) from bb_inventory_v2.lot where product_code='SKU' and scope_key='B:A')<>4
 or (select sum(qty) from bb_inventory_v2.lot where product_code='SKU' and scope_key='B:B')<>2
 or (select qty from bb_inventory_v2.lot where product_code='SKU' and scope_key='W:P' and expiry_key='2027-05-01')<>2
 or (select value_usd from bb_inventory_v2.pool where product_code='SKU' and pool_key='GOOD')<>22
 then raise exception 'Transfer/Back Sale conservation';end if;
 if (select sum(value_usd) from bb_inventory_v2.stock_scope_rows())<>22 then raise exception 'Scope valuation rounding discrepancy';end if;
end$$;
insert into public.stock_batch_items values('A','SKU',2,2);
do $$declare j jsonb; payload jsonb;begin
 j:=bb_inventory_v2.scope_plan('B:A');
 if (j->'SKU'->>'quantity')::numeric<>4 or (j->'SKU'->>'inventoryCostVersion')::integer<>2 then raise exception 'Canonical scope plan mismatch';end if;
 payload:=bb_inventory_v2.unified_flow_payload('{"items":[{"productCode":"SKU","qty":3,"purchasedQty":999,"zeroCostQty":0,"expiryParts":[{"expiryDate":"2027-03-01","qty":3}]}]}','B:A');
 if (payload->'items'->0->>'purchasedQty')::numeric<>1 or (payload->'items'->0->>'zeroCostQty')::numeric<>2
 or (payload->'items'->0->>'qty')::numeric<>3 then raise exception 'Server failed to override user cost source';end if;
 begin
  update public.stock_batch_items set purchased_pending_qty_snapshot=3 where batch_id='A';
  perform bb_inventory_v2.scope_plan('B:A');
  raise exception 'MISMATCHED LEGACY PROJECTION ACCEPTED';
 exception when others then if sqlerrm not like '%Compatibility stock differs%' then raise;end if;end;
end$$;
set constraints all deferred;
-- Two same-currency bucket sale rows, different invoices with same paper
-- invoice number. V2 must use the original line identity, not paper number.
insert into public.sales_stock_sync values('i1','sale1'),('i2','sale2');
insert into public.invoice_lines values('line1','i1'),('line2','i2');
insert into public.stock_activity(transaction_id,batch_id,activity_date,product_code,qty,location_code,from_location_code,movement_id,movement_type,from_bucket,to_bucket,related_invoice_no,client_request_id,line_value)
values('s1','A','2027-01-03','SKU',2,'SELL','SELL','sale1','BATCH_SALE','BATCH_ZERO_COST','EXTERNAL','SAME','BATCH-INVOICE:line1:SKU:ZERO',0),
 ('s2',null,'2027-01-03','SKU',2,'P','P','sale2','DIRECT_SALE','WAREHOUSE_GOOD','EXTERNAL','SAME','INVOICE:line2',5);
set constraints all immediate;
do $$begin
 if abs((select sum(cogs_usd) from bb_inventory_v2.event where kind='SALE')-6.285714)>0.000001 then raise exception 'Unified sales COGS';end if;
 if (select count(*) from bb_inventory_v2.event where kind='SALE' and source_expiry='2027-03-01')<>2 then raise exception 'Sale FEFO dates';end if;
end$$;
set constraints all deferred;
-- Change the average before a partial return. Original free-bucket sale has
-- a nonzero V2 cost; reversal must restore that historical cost.
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket,purchase_item_id,expiry_date,line_value)
values('buy2','2027-01-04','SKU',3,'P','P','purchase2','PURCHASE','EXTERNAL','WAREHOUSE_GOOD','purchase-item2','2027-06-01',30);
insert into public.sales_returns values('ret1','i1','line1','2027-01-04'),('ret-old','old-invoice','old-line','2027-01-04');
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket,reference_no,client_request_id)
values('r1','2027-01-04','SKU',1,'SELL','P','return1','POSTCLOSE_SALE_RETURN','EXTERNAL','WAREHOUSE_ZERO_COST','ret1','POSTCLOSE-RETURN:ret1:SKU:ZERO_COST'),
 ('r-old','2027-01-04','SKU',1,'P','P','return-old','DIRECT_SALE_RETURN','EXTERNAL','WAREHOUSE_GOOD','ret-old','DIRECT-RETURN:ret-old:PURCHASED');
-- Cancel whole second invoice; legacy original row is reclassified exactly.
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket,reference_no,client_request_id)
values('cancel2','2027-01-04','SKU',2,'P','P','cancel-i2','INVOICE_CANCELLATION','EXTERNAL','WAREHOUSE_GOOD','i2','INVOICE-CANCEL:i2:s2');
update public.stock_activity set movement_type='CANCELLED_SALE' where transaction_id='s2';
set constraints all immediate;
do $$begin
 if abs((select sum(cogs_usd) from bb_inventory_v2.event where kind='SALE_REVERSAL')+6.214286)>0.000001 then raise exception 'Return/cancellation original cost';end if;
 if (select qty from bb_inventory_v2.lot where product_code='SKU' and scope_key='W:P' and expiry_key='infinity')<>2 then raise exception 'Unverified return expiry not Unknown';end if;
 if coalesce((select sum(cogs_usd) from bb_inventory_v2.report_cogs('2027-01-01','2027-02-01','day')),0)
 <>coalesce((select sum(cogs_usd) from bb_inventory_v2.report_cogs('2027-01-01','2027-02-01','month')),0) then raise exception 'Monthly versus daily COGS mismatch';end if;
 if (select sum(cogs_usd) from bb_inventory_v2.report_cogs('2026-12-01','2027-02-01','month') where cost_method='legacy_monthly_periodic')<>13 then raise exception 'Historical cost changed';end if;
 if (select sum(cogs_usd) from bb_inventory_v2.report_cogs('2026-12-01','2027-02-01','day') where cost_method='legacy_daily_snapshot')<>11 then raise exception 'Historical daily cost changed';end if;
 perform bb_inventory_v2.assert_balanced();
end$$;
set constraints all deferred;
-- Damage moves cost into custody, without recording COGS or an expense.
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,from_location_code,movement_id,movement_type,from_bucket,to_bucket)
values('damaged','2027-01-05','SKU',1,'P','P','damage','STOCK_DAMAGE','WAREHOUSE_GOOD','DAMAGED');
insert into public.bb_flow_expiry values('damage-req',1,'damage','SKU','W:P','D:P','2027-03-01',1,auth.uid(),null);
set constraints all immediate;
do $$begin
 if (select count(*) from bb_inventory_v2.event where kind='DAMAGE' and cogs_usd=0 and expense_usd=0 and value_usd>0)<>1
 then raise exception 'Damage custody not value preserving';end if;
end$$;
set constraints all deferred;
-- Staff allowance must post actual unified carrying value BEFORE existing
-- generated expense. Source happens to have legacy zero-cost label.
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,from_location_code,movement_id,movement_type,from_bucket,to_bucket,line_value)
values('allow','2027-01-05','SKU',1,'P','P','allowance','STAFF_ALLOWANCE','WAREHOUSE_ZERO_COST','EXTERNAL',0);
do $$declare x numeric; booked numeric;begin
 x:=bb_inventory_v2.post_allowance('allowance','[{"productCode":"SKU","qty":1,"expiryDate":"2027-03-01"}]',auth.uid());
 booked:=round(x,2);
 if x<=0 then raise exception 'Allowance was incorrectly free';end if;
 insert into public.expenses values('EXP-fixture','allowance','Staff Allowance','Inventory','USD',1,booked,booked,booked,0,'PAID');
 perform bb_inventory_v2.verify_allowance('allowance','EXP-fixture');
 if (select carrying_value from bb_inventory_v2.allowance_expense where movement_id='allowance')<>x then raise exception 'Allowance financial link mismatch';end if;
end$$;
set constraints all immediate;
do $$begin
 if (select count(*) from bb_inventory_v2.event where kind='STAFF_ALLOWANCE' and cogs_usd=0 and expense_usd>0)<>1 then raise exception 'Allowance counted as COGS or missed';end if;
end$$;
-- Rollback-only failure tests: unsupported/incomplete movement, over-return,
-- old history mutations, and app direct access, with no partial posting.
do $$begin
 begin
  insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,movement_id,movement_type)
  values('bad','2027-01-04','SKU',1,'P','bad','STOCK_ADJUSTMENT');
  raise exception 'UNSUPPORTED WAS ACCEPTED';
 exception when others then if sqlerrm not like '%does not support%' then raise;end if;end;
 begin
  insert into public.stock_activity(transaction_id,batch_id,activity_date,product_code,qty,location_code,from_location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket)
  values('missing-plan','C','2027-01-04','SKU',1,'SELL','P','SELL','missing-plan','BATCH_STOCK','WAREHOUSE_GOOD','BATCH_PENDING');
  raise exception 'MISSING EXPIRY ACCEPTED';
 exception when others then if sqlerrm not like '%Explicit expiry allocation%' then raise;end if;end;
 begin
  update public.stock_activity set qty=999 where transaction_id='buy';
  raise exception 'EDIT ALLOWED';
 exception when others then if sqlerrm not like '%immutable compensating%' then raise;end if;end;
 begin
  delete from public.stock_activity where transaction_id='legacy-sale';
  raise exception 'DELETE ALLOWED';
 exception when others then if sqlerrm not like '%destructive stock history%' then raise;end if;end;
 begin
  insert into public.sales_returns values('over','i1','line1','2027-01-05');
  insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket,reference_no)
  values('over','2027-01-05','SKU',2,'SELL','P','over','POSTCLOSE_SALE_RETURN','EXTERNAL','WAREHOUSE_ZERO_COST','over');
  raise exception 'OVERRETURN ALLOWED';
 exception when others then if sqlerrm not like '%Original available COGS missing%' then raise;end if;end;
 if exists(select from bb_inventory_v2.bridge_row where transaction_id in ('bad','missing-plan','over')) then raise exception 'Failed transaction remained';end if;
end$$;
set local role authenticated;
do $$begin
 begin
  insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,movement_id,movement_type)
  values('injected','2027-01-05','SKU',1,'P','injected','PURCHASE');
  raise exception 'RAW DML ALLOWED';
 exception when insufficient_privilege then null;end;
 begin
  perform bb_inventory_v2.report_cogs('2027-01-01','2027-02-01','month');
  raise exception 'PRIVATE REPORT EXPOSED';
 exception when insufficient_privilege then null;end;
end$$;
reset role;
rollback;
