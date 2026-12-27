-- Inventory V2 damage clearance candidate. All helpers remain private.
-- Explicit physical expiry plan, canonical damage value and immutable links.
begin;
create table bb_inventory_v2.damage_receipt_part (
 part_id bigint generated always as identity primary key,
 source_transaction text not null,
 source_movement text not null,
 product_code text not null,
 receipt_day date not null,
 scope_key text not null check(scope_key like 'D:%' and scope_key not like 'D:HELD:%'),
 pool_key text not null check(pool_key like 'D:%'),
 expiry_key date not null check(expiry_key<>'-infinity'::date),
 qty numeric(24,6) not null check(qty>0),
 receipt_event text references bb_inventory_v2.event,
 approval_ref text,
 check((receipt_event is not null)<>(approval_ref is not null))
);
create unique index damage_receipt_event_part on bb_inventory_v2.damage_receipt_part(source_transaction,receipt_event) where receipt_event is not null;
create index damage_receipt_scope on bb_inventory_v2.damage_receipt_part(product_code,scope_key,expiry_key);
create table bb_inventory_v2.damage_clear_part (
 obligation_id text primary key references bb_inventory_v2.obligation,
 part_id bigint not null references bb_inventory_v2.damage_receipt_part,
 clearance_transaction text not null,
 qty numeric(24,6) not null check(qty>0)
);
create index on bb_inventory_v2.damage_clear_part(part_id);
alter table bb_inventory_v2.damage_receipt_part enable row level security;
alter table bb_inventory_v2.damage_clear_part enable row level security;
revoke all on bb_inventory_v2.damage_receipt_part,bb_inventory_v2.damage_clear_part from public,anon,authenticated;
create trigger damage_receipt_part_immutable before update or delete on bb_inventory_v2.damage_receipt_part for each row execute function bb_inventory_v2.protect_event();
create trigger damage_clear_part_immutable before update or delete on bb_inventory_v2.damage_clear_part for each row execute function bb_inventory_v2.protect_event();

-- New receipt groups already carry exact canonical events. Associate each
-- technical legacy receipt row with the actual group events. Explicit row
-- expiry is honored first; a split row without a date can use only the
-- remaining documented group expiry plan, never an invented expiry.
-- Historical opening receipts require separately approved attribution rows.
create function bb_inventory_v2.map_damage_receipt(p_group text)
returns void language plpgsql security invoker set search_path='' as $$
declare g bb_inventory_v2.bridge_group%rowtype;r record;e record;remain numeric;take numeric;used numeric;total numeric;
begin
 select * into g from bb_inventory_v2.bridge_group where bridge_key=p_group;
 if not found or g.kind<>'STOCK_DAMAGE' then raise exception 'Invalid damage receipt group';end if;
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||g.product_code,0));
 if exists(select 1 from bb_inventory_v2.damage_receipt_part p join bb_inventory_v2.bridge_event b on b.event_id=p.receipt_event where b.bridge_key=p_group) then
  if (select sum(p.qty) from bb_inventory_v2.damage_receipt_part p join bb_inventory_v2.bridge_event b on b.event_id=p.receipt_event where b.bridge_key=p_group)<>g.qty
  then raise exception 'Incomplete damage receipt attribution';end if;
  return;
 end if;
 for r in select a.* from public.stock_activity a join bb_inventory_v2.bridge_row b using(transaction_id)
   where b.bridge_key=p_group order by (a.expiry_date is null),a.created_at,a.transaction_id
 loop
  remain:=r.qty;
  if r.movement_type<>'STOCK_DAMAGE' or r.to_bucket is distinct from 'DAMAGED' then raise exception 'Invalid receipt source row';end if;
  for e in select ev.* from bb_inventory_v2.event ev join bb_inventory_v2.bridge_event b using(event_id)
   where b.bridge_key=p_group and ev.target_pool like 'D:%' and ev.target_scope like 'D:%' and ev.target_scope not like 'D:HELD:%'
    and (r.expiry_date is null or ev.target_expiry=r.expiry_date)
   order by ev.target_expiry nulls last,ev.event_id
  loop
   exit when remain=0;
   select coalesce(sum(qty),0) into used from bb_inventory_v2.damage_receipt_part where receipt_event=e.event_id;
   take:=least(remain,e.qty-used);
   if take<=0 then continue;end if;
   insert into bb_inventory_v2.damage_receipt_part(source_transaction,source_movement,product_code,receipt_day,scope_key,pool_key,expiry_key,qty,receipt_event)
   values(r.transaction_id,r.movement_id,g.product_code,g.business_date,e.target_scope,e.target_pool,coalesce(e.target_expiry,'infinity'::date),take,e.event_id);
   remain:=remain-take;
  end loop;
  if remain<>0 then raise exception 'Damage receipt requires reconciled source/date attribution: %',r.transaction_id;end if;
 end loop;
 select coalesce(sum(p.qty),0) into total from bb_inventory_v2.damage_receipt_part p join bb_inventory_v2.bridge_event b on b.event_id=p.receipt_event where b.bridge_key=p_group;
 if total<>g.qty then raise exception 'Damage receipt attribution quantity mismatch';end if;
end $$;

-- Route only from the original clearance wrapper after its classification,
-- client and document checks. Unlike the old source selector, this writer
-- records already-classified rows, so no economic UPDATE is necessary.
create function bb_inventory_v2.save_damage_clearance(p_payload jsonb,p_type text,p_type_label text,p_client text,p_client_name text,p_exchange_doc text,p_recovery_doc text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
 actor uuid:=auth.uid();req text:=nullif(btrim(p_payload->>'requestId'),'');old_req public.stock_movement_requests%rowtype;
 day date:=coalesce(nullif(p_payload->>'activityDate','')::date,current_date);
 loc text:=coalesce(nullif(btrim(p_payload->>'locationCode'),''),nullif(btrim(p_payload->>'warehouseLocationCode'),''),public.bb_stock_default_warehouse_internal());
 loc_name text;controller text:=nullif(btrim(p_payload->>'inventoryControllerStaffId'),'');controller_name text;
 ref text:=nullif(btrim(p_payload->>'referenceNo'),'');note text:=nullif(btrim(p_payload->>'note'),'');
 items jsonb:=p_payload->'items';item jsonb;ep jsonb;parts jsonb;sku text;seen text[]:='{}';q numeric;part_qty numeric;date_key date;expiry text;
 p public.products%rowtype;movement text;trx text;grp text;claim_kind text;claim_id text;row record;receipt record;part record;
 rem numeric;take numeric;used numeric;physical numeric;available numeric;claim_value numeric;line_value numeric;total numeric:=0;total_qty numeric:=0;booked numeric:=0;
 lines jsonb:='[]';deltas jsonb:='[]';response jsonb;
begin
 if actor is null or public.bb_is_active_user() is not true or public.bb_stock_keyin_route_access('create') is not true or public.bb_stock_ready_internal() is not true
  or not (select enabled from bb_inventory_v2.control where singleton) then raise exception 'Stock Management create access denied';end if;
 if req is null then raise exception 'Unified clearance requires a request ID';end if;
 if loc is null or public.bb_has_location_access(loc) is not true then raise exception 'Stock Location access denied';end if;
 select location_name into loc_name from public.locations where location_code=loc and active=true;
 if not found then raise exception 'Stock Location inactive';end if;
 if controller is not null then
  select staff_name into controller_name from public.staff where staff_id=controller and lower(coalesce(status,'active'))='active';
  if not found then raise exception 'Inventory Controller inactive';end if;
 end if;
 claim_kind:=case p_type when 'DEDUCT_AS_COST' then 'WRITEOFF' when 'EXCHANGE_FOR_GOOD_PRODUCTS' then 'EXCHANGE' when 'CLIENT_BUY_BACK' then 'RECOVERY' end;
 if claim_kind is null then raise exception 'Invalid clearance type';end if;
 perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
 select * into old_req from public.stock_movement_requests where request_id=req;
 if found then
  if old_req.created_by is distinct from actor or old_req.response_payload->>'requestFingerprint' is distinct from md5(p_payload::text)
   or old_req.response_payload->>'movementType' is distinct from 'DAMAGE_CLEAR' then raise exception 'Clearance request ID reused';end if;
  return old_req.response_payload||jsonb_build_object('duplicate',true);
 end if;
 if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items)=0 then raise exception 'Add at least one damaged Product';end if;
 for item in select value from jsonb_array_elements(items) loop
  sku:=nullif(btrim(item->>'productCode'),'');q:=(item->>'qty')::numeric;
  if sku is null or sku=any(seen) or q is null or q<=0 or q<>round(q,4) then raise exception 'Unique damaged SKU and valid quantity required';end if;
  if not exists(select 1 from public.products where product_code=sku and active=true and coalesce(track_stock,true) and upper(coalesce(item_type,'PRODUCT'))='PRODUCT') then raise exception 'Inactive or untracked product %',sku;end if;
  if claim_kind in ('EXCHANGE','RECOVERY') and not exists(select 1 from public.client_products where client_id=p_client and product_code=sku and active) then raise exception 'Product does not belong to selected supplier';end if;
  seen:=array_append(seen,sku);
  parts:=coalesce(item->'expiryParts',jsonb_build_array(item));part_qty:=0;
  if jsonb_typeof(parts) is distinct from 'array' or jsonb_array_length(parts)=0 then raise exception 'Damage expiry plan required';end if;
  for ep in select value from jsonb_array_elements(parts) loop
   expiry:=nullif(ep->>'expiryDate','');take:=(ep->>'qty')::numeric;
   if expiry is null or take is null or take<=0 or take<>round(take,4) then raise exception 'Damage expiry and quantity required';end if;
   date_key:=coalesce(nullif(expiry,'unknown')::date,'infinity'::date);
   if expiry<>'unknown' and not isfinite(date_key) then raise exception 'Invalid damage expiry';end if;
   part_qty:=part_qty+take;
  end loop;
  if part_qty<>q then raise exception 'Damage expiry plan quantity mismatch';end if;
 end loop;
 for sku in select unnest(seen) order by 1 loop
  perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||sku,0));
  -- Only receipts of this SKU into the actual damaged warehouse are mapped.
  for row in select distinct g.bridge_key from bb_inventory_v2.bridge_group g join bb_inventory_v2.bridge_event b using(bridge_key)
    join bb_inventory_v2.event e using(event_id) where g.kind='STOCK_DAMAGE' and g.product_code=sku and e.target_scope='D:'||loc order by 1
  loop
   perform bb_inventory_v2.map_damage_receipt(row.bridge_key);
  end loop;
 end loop;
 movement:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'movement_id','STK',6);
 for item in select value from jsonb_array_elements(items) loop
  sku:=btrim(item->>'productCode');q:=(item->>'qty')::numeric;parts:=coalesce(item->'expiryParts',jsonb_build_array(item));claim_value:=0;
  select * into p from public.products where product_code=sku;
  trx:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'transaction_id','TRX',6);
  grp:=jsonb_build_array('clearance',trx)::text;
  insert into bb_inventory_v2.bridge_group values(grp,movement,'DAMAGE_CLEAR',sku,day,loc,actor,q);
  -- Group duplicate date parts so each source part is consumed once per line.
  for ep in select jsonb_build_object('expiryDate',value->>'expiryDate','qty',sum((value->>'qty')::numeric)) from jsonb_array_elements(parts) group by value->>'expiryDate' order by value->>'expiryDate' loop
   date_key:=coalesce(nullif(ep->>'expiryDate','unknown')::date,'infinity'::date);rem:=(ep->>'qty')::numeric;
   select coalesce(sum(l.qty),0) into physical from bb_inventory_v2.lot l where l.product_code=sku and l.scope_key='D:'||loc and l.expiry_key=date_key;
   if physical<rem then raise exception 'Insufficient damaged stock at selected warehouse/expiry';end if;
   for part in select d.* from bb_inventory_v2.damage_receipt_part d
    where d.product_code=sku and d.scope_key='D:'||loc and d.expiry_key=date_key and d.receipt_day<=day order by d.receipt_day,d.source_transaction,d.part_id
   loop
    exit when rem=0;
    select coalesce(sum(c.qty),0) into used from bb_inventory_v2.damage_clear_part c where c.part_id=part.part_id;
    select coalesce(sum(l.qty),0) into available from bb_inventory_v2.lot l where l.product_code=sku and l.pool_key=part.pool_key and l.scope_key=part.scope_key and l.expiry_key=date_key;
    take:=least(rem,part.qty-used,available);
    if take<=0 then continue;end if;
    claim_id:=jsonb_build_array('clearance',trx,part.part_id)::text;
    claim_value:=claim_value+bb_inventory_v2.open_damage_claim(claim_id,claim_kind,day,actor::text,sku,part.scope_key,part.pool_key,nullif(date_key,'infinity'::date),take,trx);
    insert into bb_inventory_v2.damage_clear_part values(claim_id,part.part_id,trx,take);
    insert into bb_inventory_v2.bridge_event select source_event,grp from bb_inventory_v2.obligation where obligation_id=claim_id;
    rem:=rem-take;
   end loop;
   if rem<>0 then raise exception 'Unreconciled damage source quantity at selected warehouse/expiry';end if;
  end loop;
  line_value:=round(claim_value,2);
  insert into public.stock_activity(transaction_id,activity_date,activity_type,product_code,product_name_snapshot,qty,unit_snapshot,location_code,from_location_code,location_name_snapshot,
   inventory_controller_staff_id,inventory_controller_name_snapshot,reference_no,note,source_created_at,movement_id,flow,movement_type,from_bucket,to_bucket,source_entity_type,source_id,source_name,
   damage_source,unit_cost,line_value,client_request_id,damage_clearance_type,client_id,client_name_snapshot,expiry_date)
  values(trx,day,'Damaged Stock Cleared',sku,p.product_name,q,coalesce(p.unit,''),loc,loc,loc_name,controller,controller_name,ref,note,now(),movement,'OUTFLOW','DAMAGE_CLEAR','DAMAGED','CLEARED','BB_DAMAGE_CLEAR_UNIFIED','UNIFIED',p.product_name,
   'CLEARANCE',round(claim_value/q,4),line_value,req,p_type,p_client,p_client_name,case when jsonb_array_length(parts)=1 then nullif(parts->0->>'expiryDate','unknown')::date end);
  insert into bb_inventory_v2.bridge_row values(trx,grp,'DAMAGED','CLEARED',q);
  insert into public.stock_damage_clear_allocations(damage_transaction_id,damage_movement_id,clear_transaction_id,clear_movement_id,product_code,clearance_type,allocated_qty)
  select d.source_transaction,d.source_movement,trx,movement,sku,p_type,sum(c.qty)
  from bb_inventory_v2.damage_clear_part c join bb_inventory_v2.damage_receipt_part d using(part_id)
  where c.clearance_transaction=trx group by d.source_transaction,d.source_movement;
  if claim_kind='EXCHANGE' then
   insert into public.stock_damage_exchange_items(clearance_movement_id,clearance_transaction_id,clearance_date,product_code,product_name_snapshot,unit_snapshot,exchange_qty,received_qty,unit_cost,exchange_value,status,client_id,client_name_snapshot,exchange_document_no,reference_no,note,created_by)
   values(movement,trx,day,sku,p.product_name,coalesce(p.unit,''),q,0,round(claim_value/q,6),line_value,'PENDING',p_client,p_client_name,p_exchange_doc,ref,note,actor);
  elsif claim_kind='RECOVERY' then
   if line_value=0 and claim_value>0 then raise exception 'Sub-cent recovery requires approved rounding disposition';end if;
   insert into public.stock_damage_recovery_items(clearance_movement_id,clearance_transaction_id,clearance_date,product_code,product_name_snapshot,unit_snapshot,recovery_qty,unit_cost,recovery_value,recovered_amount_usd,currency,status,client_id,client_name_snapshot,recovery_document_no,reference_no,note,created_by)
   values(movement,trx,day,sku,p.product_name,coalesce(p.unit,''),q,round(claim_value/q,6),line_value,0,'USD',case when line_value=0 then 'SETTLED' else 'PENDING' end,p_client,p_client_name,p_recovery_doc,ref,note,actor);
  end if;
  total:=total+claim_value;booked:=booked+line_value;total_qty:=total_qty+q;
  lines:=lines||jsonb_build_array(jsonb_build_object('transactionId',trx,'productCode',sku,'productName',p.product_name,'qty',q,'unit',p.unit,'unitCost',round(claim_value/q,6),'lineValue',line_value,'carryingValueUsd',claim_value,'fromBucket','DAMAGED','toBucket','CLEARED','expiryParts',parts));
  deltas:=deltas||jsonb_build_array(jsonb_build_object('productCode',sku,'productName',p.product_name,'warehouseDelta',0,'batchPendingDelta',0,'totalGoodDelta',0,'damagedDelta',-q));
 end loop;
 response:=jsonb_build_object('success',true,'version','DAMAGE-CLEARANCE-UNIFIED','inventoryCostVersion',2,'requestId',req,'movementId',movement,'flow','OUTFLOW','movementType','DAMAGE_CLEAR','activityDate',day,'locationCode',loc,'locationName',loc_name,'totalQty',total_qty,'totalValue',booked,'carryingValueUsd',total,
  'clearanceType',p_type,'clearanceTypeLabel',p_type_label,'damageAuditAllocated',true,'exchangePendingCreated',claim_kind='EXCHANGE','recoveryPendingCreated',claim_kind='RECOVERY','clientId',coalesce(p_client,''),'clientName',coalesce(p_client_name,''),'exchangeDocumentNo',coalesce(p_exchange_doc,''),'recoveryDocumentNo',coalesce(p_recovery_doc,''),'lines',lines,'deltas',deltas,
  'revision',public.bb_stock_touch_revision_internal(),'requestFingerprint',md5(p_payload::text),'message','Damaged Stock cleared successfully.');
 insert into public.stock_movement_requests(request_id,movement_id,response_payload,created_by) values(req,movement,response,actor);
 return response;
end $$;

-- Validate the linked claim before the original, admin-only monetary writer.
-- At cutover unposted pre-cutover claims must be seeded from approved history.
create function bb_inventory_v2.assert_writeoff_basis(p_clearance text,p_day date,p_qty numeric,p_booked numeric)
returns void language plpgsql security invoker set search_path='' as $$
declare c record;total numeric:=0;q numeric:=0;
begin
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-clearance:'||p_clearance,0));
 for c in select * from bb_inventory_v2.obligation where source_ref=p_clearance and kind='WRITEOFF' order by obligation_id loop
  total:=total+bb_inventory_v2.settlement_basis(c.obligation_id,'WRITEOFF',c.qty,p_day);q:=q+c.qty;
 end loop;
 if q=0 or q is distinct from p_qty or round(total,2) is distinct from p_booked then raise exception 'Writeoff requires reconciled V2 claims and carrying value';end if;
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
