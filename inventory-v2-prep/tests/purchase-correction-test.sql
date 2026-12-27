\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update bb_inventory_v2.control set cutover=date_trunc('month',now() at time zone 'Asia/Phnom_Penh')::date,snapshot_ref='PURCHASE_TEST',enabled=true;
insert into public.purchases(purchase_id,status,purchase_date,client_invoice_number,grand_total,subtotal,discount,payable,client_id)
 values('P1','Open',(now() at time zone 'Asia/Phnom_Penh')::date,'SUP1',20,20,0,20,'C');
insert into public.purchase_items(purchase_item_id,purchase_id,line_no,product_code,product_name_snapshot,qty,promotion_qty,unit_price,amount,allocated_discount,inventory_cost_amount,effective_unit_cost)
 values('PI1','P1',1,'PC','Costed product',10,0,2,20,0,20,2);
insert into public.stock_activity(transaction_id,movement_id,movement_type,activity_date,product_code,qty,location_code,from_bucket,to_bucket,to_location_code,purchase_item_id,expiry_date,unit_cost,line_value)
 values('PC-RECEIPT','PC-MOVEMENT','PURCHASE',(now() at time zone 'Asia/Phnom_Penh')::date,'PC',10,'P','EXTERNAL','WAREHOUSE_GOOD','P','PI1','2029-01-01',2,20);
set constraints all immediate;
do $$
declare d date:=(now() at time zone 'Asia/Phnom_Penh')::date; a text:=auth.uid()::text; e bb_inventory_v2.event%rowtype; receipt text; report jsonb;
begin
 select event_id into strict receipt from bb_inventory_v2.event where kind='PURCHASE_RECEIPT';
 perform bb_inventory_v2.post('free','FREE_RECEIPT','PC',d,a,'free',10,null,'W:P',null,'2029-01-01',0);
 e:=bb_inventory_v2.post('sale','SALE','PC',d,a,'sale',10,'W:P',null,'2029-01-01');
 if e.cogs_usd<>10 then raise exception 'Before correction COGS';end if;
 -- Damage transfers 2 units; 1 purchase share travels to the damage pool.
 perform bb_inventory_v2.post('damage','DAMAGE','PC',d,a,'damage',2,'W:P','D:1','2029-01-01','2029-01-01');
 -- Original cost preserved; $10 additional supplier cost, $5 retained
 -- across good and damage, $5 expensed as variance.
 perform public.bb_purchase_edit_costs('P1','{"items":[{"purchaseItemId":"PI1","unitPrice":3}],"discount":0}');
 if (select line_value from public.stock_activity where transaction_id='PC-RECEIPT')<>20
 or (select value_usd from bb_inventory_v2.pool where product_code='PC' and pool_key='GOOD')<>12
 or (select value_usd from bb_inventory_v2.pool where product_code='PC' and pool_key='D:damage')<>3
 or (select cogs_usd from bb_inventory_v2.event where event_id='sale')<>10
 or not exists(select 1 from bb_inventory_v2.purchase_cost_adjustment where variance_usd=5 and inventory_delta_usd=5)
 then raise exception 'Purchase correction failed';end if;
 -- Retry same target, no duplicates.
 perform public.bb_purchase_edit_costs('P1','{"items":[{"purchaseItemId":"PI1","unitPrice":3}],"discount":0}');
 if (select count(*) from bb_inventory_v2.purchase_cost_adjustment)<>1 then raise exception 'Duplicate correction';end if;
 e:=bb_inventory_v2.post('return','SALE_REVERSAL','PC',d,a,'return',2,null,'W:P',null,'2029-01-01',null,null,'sale');
 if e.cogs_usd<>-2 then raise exception 'Return did not restore original COGS';end if;
 perform public.bb_purchase_edit_costs('P1','{"items":[{"purchaseItemId":"PI1","unitPrice":2}],"discount":0}');
 if not exists(select 1 from bb_inventory_v2.purchase_cost_adjustment where variance_usd=-4 and inventory_delta_usd=-6)
 then raise exception 'Negative variance/return attribution failed';end if;
 report:=bb_inventory_v2.purchase_variance_report(d,d+1);
 if (report->>'varianceExactUSD')::numeric<>1 or (report->>'inventoryDeltaExactUSD')::numeric<>-1 then raise exception 'Variance report wrong %',report;end if;
 -- Execute the real currency-aware editor too, converting KHR at the stated rate.
 perform public.bb_purchase_edit_save('P1',jsonb_build_object(
  'currencyVersion','1','editLines',false,'editStamp',(select updated_at::text from public.purchases where purchase_id='P1'),
  'purchaseRate',4000,'discount',0,'discountKHR',0,'items',jsonb_build_array(jsonb_build_object(
   'purchaseItemId','PI1','productCode','PC','qty',10,'promotionQty',0,'unitPrice',10000,'currency','KHR'))));
 if not exists(select 1 from bb_inventory_v2.purchase_cost_adjustment where variance_usd=2 and inventory_delta_usd=3)
  or (select effective_unit_cost from public.purchase_items where purchase_item_id='PI1')<>2.5
 then raise exception 'Currency-aware correction failed';end if;
 -- Opening receipt with missing lineage is not silently repriced.
 insert into public.stock_purchase_receipt_baseline values('PI1',1);
 begin
  perform public.bb_purchase_edit_save('P1',jsonb_build_object('currencyVersion','1','editLines',false,
   'editStamp',(select updated_at::text from public.purchases where purchase_id='P1'),'purchaseRate',4000,
   'items',jsonb_build_array(jsonb_build_object('purchaseItemId','PI1','productCode','PC','qty',10,
    'promotionQty',0,'unitPrice',16000,'currency','KHR'))));
  raise exception 'Missing provenance was accepted';
 exception when others then if sqlerrm not like 'Opening receipt attribution%' then raise;end if;end;
 if (select unit_price from public.purchase_items where purchase_item_id='PI1')<>2.5 then raise exception 'Failed correction partially changed invoice';end if;
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
 begin
  perform public.bb_purchase_edit_costs('P1','{"items":[{"purchaseItemId":"PI1","unitPrice":5}],"discount":0}');
  raise exception 'Unauthorized correction accepted';
 exception when others then if sqlerrm<>'Admin only' then raise;end if;end;
end $$;
rollback;
