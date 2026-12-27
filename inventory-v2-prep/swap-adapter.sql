-- Exact legacy stock swap integration candidate; invoked only by the patched
-- permission-checked bb_stock_save_adjustment. The old source buckets remain
-- technical quantity counters. The V2 journal is the sole future cost basis.
begin;
create function bb_inventory_v2.save_legacy_swap(
 p_payload jsonb,p_request text,p_day date,p_location text,p_location_name text,
 p_controller text,p_controller_name text,p_reason text,p_reason_name text,p_reference text,p_note text
) returns jsonb language plpgsql security invoker set search_path='' as $$
declare
 actor uuid:=auth.uid();scope_v2 text:='W:'||p_location;items jsonb:=p_payload->'items';item jsonb;part jsonb;
 outs jsonb:='[]';ins jsonb:='[]';seen text[]:='{}';code text;direction text;q numeric;part_qty numeric;expiry text;
 p public.products%rowtype;movement text;key text;ev record;row_id text;
 current_paid numeric;current_zero numeric;available numeric;old_qty jsonb:='{}';counts jsonb:='{}';
 total numeric;total_qty numeric;booked numeric;out_value numeric:=0;in_value numeric:=0;out_exact numeric:=0;in_exact numeric:=0;
 row_value numeric;piece_value numeric;piece_qty numeric;remaining numeric;split_bucket text;split_id integer;
 line_total numeric;line_qty numeric;delta_p numeric;delta_z numeric;delta numeric;
 lines jsonb:='[]';deltas jsonb:='[]';response jsonb;rev text;before_qty numeric;
begin
 if actor is null or public.bb_is_active_user() is not true or public.bb_stock_keyin_route_access('create') is not true
 or public.bb_has_location_access(p_location) is not true or p_controller is distinct from public.bb_actor_staff_id() or not (select enabled from bb_inventory_v2.control where singleton)
 then raise exception 'Stock swap access denied';end if;
 if nullif(p_request,'') is null or jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items)<2 then raise exception 'Invalid stock swap';end if;
 -- The enclosing writer acquired BB_STOCK_WRITE already. Keep it here too
 -- for direct privileged integrations and acquire SKU locks before reading.
 perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
 for item in select value from jsonb_array_elements(items) loop
  code:=nullif(btrim(item->>'productCode'),'');
  if code is null or code=any(seen) then raise exception 'Unique stock SKU required';end if;
  seen:=array_append(seen,code);
  select * into p from public.products where product_code=code and coalesce(active,true) and coalesce(track_stock,true) and upper(coalesce(item_type,'PRODUCT'))='PRODUCT';
  if not found then raise exception 'Invalid tracked stock product %',code;end if;
  direction:=upper(btrim(item->>'direction'));
  if direction='INCREASE' then direction:='IN';elsif direction='DECREASE' then direction:='OUT';end if;
  q:=(item->>'qty')::numeric;
  if direction is null or direction not in ('IN','OUT') or q is null or q<=0 or q<>round(q,4)
   or jsonb_typeof(item->'expiryParts') is distinct from 'array' or jsonb_array_length(item->'expiryParts')=0
   then raise exception 'Swap requires quantity and expiry plan';end if;
  part_qty:=0;
  for part in select value from jsonb_array_elements(item->'expiryParts') loop
   expiry:=nullif(part->>'expiryDate','');piece_qty:=(part->>'qty')::numeric;
   if expiry is null or (direction='IN' and expiry='unknown') or piece_qty is null or piece_qty<=0 or piece_qty<>round(piece_qty,4) then raise exception 'Verified swap expiry/quantity required';end if;
   part_qty:=part_qty+piece_qty;
   if direction='OUT' then outs:=outs||jsonb_build_array(jsonb_build_object('productCode',code,'qty',piece_qty,'expiryDate',expiry));
   else ins:=ins||jsonb_build_array(jsonb_build_object('productCode',code,'qty',piece_qty,'expiryDate',expiry));end if;
  end loop;
  if q<>part_qty then raise exception 'Swap expiry quantity mismatch';end if;
 end loop;
 for code in select unnest(seen) order by 1 loop
  perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||code,0));
  -- Legacy technical paid/free counts must agree with physical V2 stock.
  select coalesce(sum(case when a.to_bucket='WAREHOUSE_GOOD' and coalesce(a.to_location_code,a.location_code)=p_location then a.qty else 0 end -
    case when a.from_bucket='WAREHOUSE_GOOD' and coalesce(a.from_location_code,a.location_code)=p_location then a.qty else 0 end),0),
   coalesce(sum(case when a.to_bucket='WAREHOUSE_ZERO_COST' and coalesce(a.to_location_code,a.location_code)=p_location then a.qty else 0 end -
    case when a.from_bucket='WAREHOUSE_ZERO_COST' and coalesce(a.from_location_code,a.location_code)=p_location then a.qty else 0 end),0)
  into current_paid,current_zero from public.stock_activity a where a.product_code=code;
  select coalesce(sum(l.qty),0) into available from bb_inventory_v2.lot l where l.product_code=code and l.pool_key='GOOD' and l.scope_key=scope_v2;
  if current_paid<0 or current_zero<0 or current_paid+current_zero<>available then raise exception 'Legacy/V2 stock mismatch for %',code;end if;
  old_qty:=jsonb_set(old_qty,array[code],to_jsonb(available),true);
  counts:=jsonb_set(counts,array[code],jsonb_build_object('p',current_paid,'z',current_zero),true);
 end loop;
 movement:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'movement_id','STK',6);
 total:=bb_inventory_v2.post_swap(movement,p_day,actor::text,scope_v2,outs,ins);
 booked:=round(total,2);
 select sum((x->>'qty')::numeric) into total_qty from jsonb_array_elements(outs) x;
 -- Link V2 events to real stock_activity documents. Allocate cent
 -- snapshots cumulatively by direction so legacy total also balances.
 for item in select value from jsonb_array_elements(items) loop
  code:=btrim(item->>'productCode');direction:=upper(btrim(item->>'direction'));
  if direction='INCREASE' then direction:='IN';elsif direction='DECREASE' then direction:='OUT';end if;
  q:=(item->>'qty')::numeric;before_qty:=(old_qty->>code)::numeric;
  select * into p from public.products where product_code=code;
  key:=jsonb_build_array('swap',movement,code)::text;
  insert into bb_inventory_v2.bridge_group values(key,movement,'STOCK_ADJUSTMENT',code,p_day,p_location,actor,q);
  current_paid:=(counts->code->>'p')::numeric;current_zero:=(counts->code->>'z')::numeric;
  line_total:=0;line_qty:=0;delta_p:=0;delta_z:=0;
  -- Request IDs contain ordered part numbers, but exact sum does not rely
  -- on the order. This order is stable for deterministic cent rounding.
  for ev in select * from bb_inventory_v2.event e where e.request_ref=movement and e.product_code=code and e.kind=case when direction='OUT' then 'SWAP_OUT' else 'SWAP_IN' end order by e.event_id loop
   insert into bb_inventory_v2.bridge_event values(ev.event_id,key);
   if direction='OUT' then
    out_exact:=out_exact+ev.value_usd;row_value:=round(out_exact,2)-out_value;out_value:=out_value+row_value;
    remaining:=ev.qty;split_id:=0;
    -- Consume zero technical units first; never select a valuation source.
    while remaining>0 loop
     split_id:=split_id+1;
     if current_zero>0 then
      piece_qty:=least(current_zero,remaining);current_zero:=current_zero-piece_qty;delta_z:=delta_z-piece_qty;split_bucket:='WAREHOUSE_ZERO_COST';
     else
      piece_qty:=remaining;current_paid:=current_paid-piece_qty;delta_p:=delta_p-piece_qty;split_bucket:='WAREHOUSE_GOOD';
      if current_paid<0 then raise exception 'Insufficient legacy compatibility stock';end if;
     end if;
     piece_value:=case when piece_qty=remaining then row_value else round(row_value*piece_qty/remaining,2) end;
     remaining:=remaining-piece_qty;row_value:=row_value-piece_value;
     row_id:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'transaction_id','TRX',6);
     insert into public.stock_activity(transaction_id,activity_date,activity_type,product_code,product_name_snapshot,qty,unit_snapshot,
      location_code,from_location_code,location_name_snapshot,inventory_controller_staff_id,inventory_controller_name_snapshot,reference_no,note,source_created_at,movement_id,flow,movement_type,
      from_bucket,to_bucket,source_entity_type,source_id,source_name,unit_cost,line_value,expiry_date,client_request_id)
     values(row_id,p_day,'Stock Swap Out',code,p.product_name,piece_qty,coalesce(p.unit,''),p_location,p_location,p_location_name,p_controller,p_controller_name,p_reference,p_note,now(),movement,'OUTFLOW','STOCK_ADJUSTMENT',
      split_bucket,'ADJUSTMENT_SWAP','ADJUSTMENT_SWAP',p_reason,p_reason_name,round(ev.value_usd/ev.qty,4),-piece_value,ev.source_expiry,p_request);
     insert into bb_inventory_v2.bridge_row values(row_id,key,split_bucket,'ADJUSTMENT_SWAP',piece_qty);
     line_total:=line_total-piece_value;line_qty:=line_qty+piece_qty;
    end loop;
   else
    in_exact:=in_exact+ev.value_usd;row_value:=round(in_exact,2)-in_value;in_value:=in_value+row_value;
    row_id:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'transaction_id','TRX',6);
    insert into public.stock_activity(transaction_id,activity_date,activity_type,product_code,product_name_snapshot,qty,unit_snapshot,
      location_code,to_location_code,location_name_snapshot,inventory_controller_staff_id,inventory_controller_name_snapshot,reference_no,note,source_created_at,movement_id,flow,movement_type,
      from_bucket,to_bucket,source_entity_type,source_id,source_name,unit_cost,line_value,expiry_date,client_request_id)
    values(row_id,p_day,'Stock Swap In',code,p.product_name,ev.qty,coalesce(p.unit,''),p_location,p_location,p_location_name,p_controller,p_controller_name,p_reference,p_note,now(),movement,'INFLOW','STOCK_ADJUSTMENT',
      'ADJUSTMENT_SWAP','WAREHOUSE_GOOD','ADJUSTMENT_SWAP',p_reason,p_reason_name,round(ev.value_usd/ev.qty,4),row_value,ev.target_expiry,p_request);
    insert into bb_inventory_v2.bridge_row values(row_id,key,'ADJUSTMENT_SWAP','WAREHOUSE_GOOD',ev.qty);
    delta_p:=delta_p+ev.qty;line_total:=line_total+row_value;line_qty:=line_qty+ev.qty;
   end if;
  end loop;
  if line_qty<>q then raise exception 'Swap bridge quantity mismatch';end if;
  delta:=delta_p+delta_z;
  if delta<>(case when direction='OUT' then -q else q end) then raise exception 'Swap compatibility delta mismatch';end if;
  lines:=lines||jsonb_build_array(jsonb_build_object('productCode',code,'productName',p.product_name,'unit',p.unit,'direction',direction,'qty',q,'beforeQty',before_qty,'afterQty',before_qty+delta,'transferCost',round(abs(line_total)/q,4),'valueImpact',line_total));
  deltas:=deltas||jsonb_build_array(jsonb_build_object('productCode',code,'productName',p.product_name,'warehouseDelta',delta,'warehousePurchasedDelta',delta_p,'warehouseZeroCostDelta',delta_z,'batchPendingDelta',0,'totalGoodDelta',delta,'damagedDelta',0));
 end loop;
 if out_exact<>total or in_exact<>total or out_value<>booked or in_value<>booked then raise exception 'Swap compatibility value mismatch';end if;
 rev:=public.bb_stock_touch_revision_internal();
 response:=jsonb_build_object('success',true,'version','STOCK-SWAP-ADJUSTMENT-V2-UNIFIED','inventoryCostVersion',2,'revision',rev,
  'requestId',p_request,'movementId',movement,'movementType','STOCK_ADJUSTMENT','activityDate',p_day::text,'locationCode',p_location,'locationName',p_location_name,
  'controllerId',p_controller,'controllerName',p_controller_name,'reasonCode',p_reason,'reasonName',p_reason_name,
  'totalOutQty',total_qty,'totalInQty',total_qty,'transferCost',round(total/total_qty,6),'totalOutValue',booked,'totalInValue',booked,
  'inventoryValueChange',0,'carryingValueUsd',total,'lines',lines,'deltas',deltas,
  'requestFingerprint',md5(p_payload::text),'message','Stock swap saved. Unified inventory carrying value and total quantity conserved.');
 insert into public.stock_movement_requests(request_id,movement_id,response_payload,created_by) values(p_request,movement,response,actor);
 return response;
end $$;
revoke execute on function bb_inventory_v2.save_legacy_swap(jsonb,text,date,text,text,text,text,text,text,text,text) from public,anon,authenticated;
commit;
