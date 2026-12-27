-- V2 exchange receipts restore the original carrying claim, not the
-- replacement SKU's average. The calling legacy RPC has already validated
-- active location, controller, quantities and same-product-group rules.
begin;
create function bb_inventory_v2.save_exchange_receipt(p_payload jsonb,p_request text,p_day date,p_location text,p_location_name text,p_controller text,p_controller_name text,p_reference text,p_note text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
 actor uuid:=auth.uid();items jsonb:=p_payload->'items';item jsonb;part jsonb;parts jsonb;claim record;sku text;code text;seen bigint[]:='{}';
 x public.stock_damage_exchange_items%rowtype;p public.products%rowtype;exchange_id bigint;q numeric;pq numeric;rem numeric;take numeric;expiry date;n int;
 prior_qty numeric;prior_value numeric;claim_qty numeric;claim_value numeric;remaining_claim numeric;line_exact numeric;line_booked numeric;total_exact numeric:=0;total_booked numeric:=0;total_qty numeric:=0;
 movement text;trx text;grp text;doc text;lines jsonb:='[]';deltas jsonb:='[]';response jsonb;
begin
 if actor is null or public.bb_is_active_user() is not true or public.bb_stock_keyin_route_access('create') is not true or public.bb_has_location_access(p_location) is not true
  or public.bb_stock_ready_internal() is not true or not (select enabled from bb_inventory_v2.control where singleton)
 then raise exception 'Exchange receipt access denied';end if;
 if nullif(btrim(p_request),'') is null or jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items)=0 then raise exception 'Invalid exchange receipt request';end if;
 perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
 -- Validate replacement products and explicit actual incoming dates.
 for item in select value from jsonb_array_elements(items) loop
  exchange_id:=(item->>'exchangeItemId')::bigint;
  if exchange_id is null or exchange_id=any(seen) then raise exception 'Unique exchange item required';end if;
  seen:=array_append(seen,exchange_id);
  select * into x from public.stock_damage_exchange_items where exchange_item_id=exchange_id for update;
  if not found or x.status not in ('PENDING','PARTIAL') then raise exception 'Exchange item unavailable';end if;
  q:=(item->>'qty')::numeric;sku:=coalesce(nullif(btrim(item->>'replacementProductCode'),''),x.product_code);
  if q is null or q<=0 or q<>round(q,4) or q>x.exchange_qty-x.received_qty then raise exception 'Exchange quantity exceeds remaining or invalid';end if;
  if not exists(select 1 from public.products where product_code=sku and active=true and coalesce(track_stock,true) and upper(coalesce(item_type,'PRODUCT'))='PRODUCT') then raise exception 'Invalid replacement SKU';end if;
  -- Repeat legacy cross-SKU permission at the private boundary.
  if sku<>x.product_code and not exists(select 1 from public.product_group_mapping a join public.product_group_mapping b using(group_code)
   where a.product_code=x.product_code and b.product_code=sku and a.use_group and b.use_group and lower(coalesce(a.status,'active'))='active' and lower(coalesce(b.status,'active'))='active') then raise exception 'Replacement must belong to same active Product Group';end if;
  parts:=coalesce(item->'expiryParts',jsonb_build_array(item));pq:=0;
  if jsonb_typeof(parts) is distinct from 'array' or jsonb_array_length(parts)=0 then raise exception 'Replacement expiry plan required';end if;
  for part in select value from jsonb_array_elements(parts) loop
   expiry:=nullif(part->>'expiryDate','unknown')::date;take:=(part->>'qty')::numeric;
   if expiry is null or not isfinite(expiry) or take is null or take<=0 or take<>round(take,4) then raise exception 'Actual replacement expiry and quantity required';end if;
   pq:=pq+take;
  end loop;
  if pq<>q then raise exception 'Exchange expiry plan quantity mismatch';end if;
 end loop;
 -- Acquire all destination SKU locks in deterministic order before posting.
 for code in select distinct coalesce(nullif(btrim(j->>'replacementProductCode'),''),i.product_code)
   from jsonb_array_elements(items) j join public.stock_damage_exchange_items i on i.exchange_item_id=(j->>'exchangeItemId')::bigint order by 1
 loop
  perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||code,0));
 end loop;
 movement:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'movement_id','STK',6);
 for item in select value from jsonb_array_elements(items) loop
  exchange_id:=(item->>'exchangeItemId')::bigint;
  select * into x from public.stock_damage_exchange_items where exchange_item_id=exchange_id for update;
  q:=(item->>'qty')::numeric;sku:=coalesce(nullif(btrim(item->>'replacementProductCode'),''),x.product_code);parts:=coalesce(item->'expiryParts',jsonb_build_array(item));
  select * into p from public.products where product_code=sku;
  -- Match the legacy pending register to its immutable V2 claim set. Existing
  -- unresolved historical exchanges need approved opening obligations.
  perform pg_advisory_xact_lock(hashtextextended('bb-inv2-clearance:'||x.clearance_transaction_id,0));
  select coalesce(sum(o.qty),0),coalesce(sum(o.value_usd),0) into claim_qty,claim_value from bb_inventory_v2.obligation o where o.source_ref=x.clearance_transaction_id and o.kind='EXCHANGE' and o.product_code=x.product_code;
  select coalesce(sum(s.qty),0),coalesce(sum(s.basis_usd),0) into prior_qty,prior_value from bb_inventory_v2.obligation_settlement s join bb_inventory_v2.obligation o using(obligation_id)
   where o.source_ref=x.clearance_transaction_id and o.kind='EXCHANGE';
  if claim_qty is distinct from x.exchange_qty or round(claim_value,2) is distinct from x.exchange_value or prior_qty is distinct from x.received_qty then raise exception 'Exchange register requires reconciled V2 claim';end if;
  trx:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'transaction_id','TRX',6);
  grp:=jsonb_build_array('replacement',trx)::text;
  insert into bb_inventory_v2.bridge_group values(grp,movement,'DAMAGE_EXCHANGE_RECEIVE',sku,p_day,p_location,actor,q);
  line_exact:=0;n:=0;
  for part in select value from jsonb_array_elements(parts) loop
   expiry:=(part->>'expiryDate')::date;rem:=(part->>'qty')::numeric;
   for claim in select o.* from bb_inventory_v2.obligation o join bb_inventory_v2.advanced_document d on d.document_id=o.obligation_id
    where o.source_ref=x.clearance_transaction_id and o.kind='EXCHANGE' and o.product_code=x.product_code order by d.business_date,o.obligation_id
   loop
    exit when rem=0;
    select remaining_qty into remaining_claim from bb_inventory_v2.open_obligations where obligation_id=claim.obligation_id;
    take:=least(rem,remaining_claim);if take<=0 then continue;end if;
    n:=n+1;doc:=jsonb_build_array('exchange',trx,n)::text;
    line_exact:=line_exact+bb_inventory_v2.receive_claim(doc,claim.obligation_id,p_day,actor::text,sku,'W:'||p_location,expiry,take);
    insert into bb_inventory_v2.bridge_event select event_id,grp from bb_inventory_v2.obligation_settlement where document_id=doc;
    rem:=rem-take;
   end loop;
   if rem<>0 then raise exception 'Exchange exceeds original unsettled claim';end if;
  end loop;
  -- Round cumulative consumption so the last receipt absorbs the cent residual.
  line_booked:=round(prior_value+line_exact,2)-round(prior_value,2);
  insert into public.stock_activity(transaction_id,activity_date,activity_type,product_code,product_name_snapshot,qty,unit_snapshot,location_code,to_location_code,location_name_snapshot,
    inventory_controller_staff_id,inventory_controller_name_snapshot,reference_no,note,source_created_at,movement_id,flow,movement_type,from_bucket,to_bucket,source_entity_type,source_id,source_name,damage_source,unit_cost,line_value,client_request_id,expiry_date)
  values(trx,p_day,'Damaged Stock Exchange Received',sku,p.product_name,q,coalesce(p.unit,''),p_location,p_location,p_location_name,p_controller,p_controller_name,p_reference,p_note,now(),movement,'INFLOW','DAMAGE_EXCHANGE_RECEIVE','EXCHANGE_PENDING','WAREHOUSE_GOOD','DAMAGE_EXCHANGE',exchange_id::text,x.clearance_movement_id,'EXCHANGE_RECEIVED',round(line_exact/q,4),line_booked,p_request,case when jsonb_array_length(parts)=1 then (parts->0->>'expiryDate')::date end);
  insert into bb_inventory_v2.bridge_row values(trx,grp,'EXCHANGE_PENDING','WAREHOUSE_GOOD',q);
  -- Original exchange basis is immutable; don't reprice the entire claim.
  update public.stock_damage_exchange_items set received_qty=received_qty+q,status=case when received_qty+q=exchange_qty then 'COMPLETED' else 'PARTIAL' end,updated_at=now() where exchange_item_id=exchange_id;
  total_exact:=total_exact+line_exact;total_booked:=total_booked+line_booked;total_qty:=total_qty+q;
  lines:=lines||jsonb_build_array(jsonb_build_object('transactionId',trx,'exchangeItemId',exchange_id,'clearanceMovementId',x.clearance_movement_id,'originalProductCode',x.product_code,'originalProductName',x.product_name_snapshot,
   'replacementProductCode',sku,'replacementProductName',p.product_name,'qty',q,'unit',p.unit,'originalUnitCost',x.unit_cost,'receivedUnitCost',round(line_exact/q,6),'lineValue',line_booked,'carryingValueUsd',line_exact,'fromBucket','EXCHANGE_PENDING','toBucket','WAREHOUSE_GOOD','expiryParts',parts));
  deltas:=deltas||jsonb_build_array(jsonb_build_object('productCode',sku,'productName',p.product_name,'warehouseDelta',q,'warehousePurchasedDelta',q,'warehouseZeroCostDelta',0,'batchPendingDelta',0,'damagedDelta',0,'totalGoodDelta',q));
 end loop;
 response:=jsonb_build_object('success',true,'version','DAMAGE-EXCHANGE-UNIFIED','inventoryCostVersion',2,'revision',public.bb_stock_touch_revision_internal(),'requestId',p_request,'movementId',movement,'flow','INFLOW','movementType','DAMAGE_EXCHANGE_RECEIVE','activityDate',p_day,'locationCode',p_location,'locationName',p_location_name,'totalQty',total_qty,'totalValue',total_booked,'carryingValueUsd',total_exact,'lines',lines,'deltas',deltas,'requestFingerprint',md5(p_payload::text),'message','Damaged Stock Exchange received successfully.');
 insert into public.stock_movement_requests(request_id,movement_id,response_payload,created_by) values(p_request,movement,response,actor);
 return response;
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
