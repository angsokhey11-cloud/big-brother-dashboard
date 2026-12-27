-- Bridge original borrowed-stock registers to the V2 in-kind obligation.
-- Both actual legacy writers retain their customer/salesman/batch permissions.
begin;

-- Borrowing must use a CURRENT documented pool. Do not silently substitute
-- last month's purchase cost for a missing average. A documented zero average
-- is legitimate; no positive expense is created just by borrowing.
create function bb_inventory_v2.borrow_basis(p_code text,p_qty numeric)
returns numeric language plpgsql security invoker set search_path='' as $$
declare p bb_inventory_v2.pool%rowtype;
begin
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||p_code,0));
 select * into p from bb_inventory_v2.pool where product_code=p_code and pool_key='GOOD' for update;
 if not found or p.qty<=0 then raise exception 'No current unified inventory average for %; approved cost basis required',p_code;end if;
 if p_qty is null or p_qty<=0 or p_qty<>round(p_qty,4) then raise exception 'Invalid borrowed quantity';end if;
 return round(p.value_usd*p_qty/p.qty,6);
end $$;

-- Shared plan validation and deterministic multi-SKU locks, before any
-- legacy batch balances, borrow item or clearance rows are mutated.
create function bb_inventory_v2.validate_borrow_plan(p_items jsonb,p_receipt boolean)
returns void language plpgsql security invoker set search_path='' as $$
declare item jsonb;part jsonb;parts jsonb;codes text[]:='{}';code text;expiry text;q numeric;pq numeric;total numeric;d date;
begin
 if auth.uid() is null or public.bb_is_active_user() is not true or public.bb_stock_keyin_route_access('create') is not true
 or not (select enabled from bb_inventory_v2.control where singleton) then raise exception 'Borrow stock access denied';end if;
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)=0 then raise exception 'Borrow lines required';end if;
 for item in select value from jsonb_array_elements(p_items) loop
  code:=nullif(btrim(item->>'productCode'),'');q:=(item->>'qty')::numeric;
  if code is null or code=any(codes) or q is null or q<=0 or q<>round(q,4) then raise exception 'Unique borrowed SKU and valid quantity required';end if;
  if not exists(select 1 from public.products where product_code=code and coalesce(active,true) and coalesce(track_stock,true) and upper(coalesce(item_type,'PRODUCT'))='PRODUCT') then raise exception 'Invalid tracked product %',code;end if;
  codes:=array_append(codes,code);parts:=coalesce(item->'expiryParts',jsonb_build_array(item));total:=0;
  if jsonb_typeof(parts) is distinct from 'array' or jsonb_array_length(parts)=0 then raise exception 'Borrow expiry plan required';end if;
  for part in select value from jsonb_array_elements(parts) loop
   expiry:=nullif(part->>'expiryDate','');pq:=(part->>'qty')::numeric;
   if expiry is null or (p_receipt and expiry='unknown') or pq is null or pq<=0 or pq<>round(pq,4) then raise exception 'Borrow expiry and quantity required';end if;
   d:=nullif(expiry,'unknown')::date;if d is not null and not isfinite(d) then raise exception 'Invalid borrow expiry';end if;
   total:=total+pq;
  end loop;
  if total<>q then raise exception 'Borrow expiry quantity mismatch';end if;
 end loop;
 for code in select unnest(codes) order by 1 loop
  perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||code,0));
 end loop;
end $$;

create function bb_inventory_v2.post_legacy_borrow(p_movement text,p_borrow text,p_batch text,p_day date,p_items jsonb,p_receipt boolean)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare actor uuid:=auth.uid();item jsonb;part jsonb;parts jsonb;sku text;scope_v2 text:='B:'||p_batch;q numeric;take numeric;n int;d date;
 g text;doc text;claim record;hdr public.stock_customer_borrows%rowtype;bi public.stock_customer_borrow_items%rowtype;b public.stock_batches%rowtype;
 rows_qty numeric;stock_qty numeric;compatible numeric;rid text;line_no int:=0;basis numeric;part_basis numeric;used numeric;cum numeric;received_qty numeric;prior_claim_qty numeric;
 rem numeric;claim_qty numeric;actual numeric;variance numeric;total_basis numeric:=0;total_actual numeric:=0;row record;details jsonb:='[]';
begin
 if actor is null or public.bb_is_active_user() is not true or public.bb_stock_keyin_route_access('create') is not true then raise exception 'Borrow actor denied';end if;
 select * into hdr from public.stock_customer_borrows where borrow_id=p_borrow;
 if not found or public.bb_has_location_access(hdr.location_code) is not true then raise exception 'Borrow source denied';end if;
 select * into b from public.stock_batches where batch_id=p_batch;
 if not found or public.bb_has_location_access(b.location_code) is not true or b.salesman_staff_id is distinct from hdr.salesman_staff_id then raise exception 'Borrow batch denied';end if;
 if p_receipt and hdr.original_batch_id is distinct from p_batch then raise exception 'Borrow original batch mismatch';end if;
 perform bb_inventory_v2.validate_borrow_plan(p_items,p_receipt);
 for item in select value from jsonb_array_elements(p_items) loop
  sku:=btrim(item->>'productCode');q:=(item->>'qty')::numeric;parts:=coalesce(item->'expiryParts',jsonb_build_array(item));n:=0;
  select * into bi from public.stock_customer_borrow_items where borrow_id=p_borrow and product_code=sku;
  if not found then raise exception 'Missing legacy borrower item';end if;
  select coalesce(sum(s.qty),0) into rows_qty from public.stock_activity s where s.movement_id=p_movement and s.product_code=sku;
  if rows_qty<>q or exists(select 1 from public.stock_activity s where s.movement_id=p_movement and s.product_code=sku and
    (s.batch_id is distinct from p_batch or s.activity_date is distinct from p_day or s.source_id is distinct from p_borrow or s.source_entity_type is distinct from 'CUSTOMER_BORROW'
    or s.movement_type is distinct from (case when p_receipt then 'CUSTOMER_BORROW' else 'CUSTOMER_BORROW_CLEAR' end)
    or (p_receipt and (s.from_bucket is distinct from 'CUSTOMER_BORROW' or s.to_bucket is distinct from 'BATCH_PENDING'))
    or (not p_receipt and (s.from_bucket not in ('BATCH_PENDING','BATCH_ZERO_COST') or s.to_bucket is distinct from 'CUSTOMER_BORROW_RETURN'))))
   then raise exception 'Borrow legacy movement mismatch';end if;
  select coalesce(sum(l.qty),0) into stock_qty from bb_inventory_v2.lot l where l.product_code=sku and l.pool_key='GOOD' and l.scope_key=scope_v2;
  select purchased_pending_qty_snapshot+zero_cost_pending_qty_snapshot into compatible from public.stock_batch_items where batch_id=p_batch and product_code=sku;
  if compatible is distinct from stock_qty+(case when p_receipt then q else -q end) then raise exception 'Borrow compatibility stock mismatch for %',sku;end if;
  select min(client_request_id) into rid from public.stock_activity where movement_id=p_movement and product_code=sku;
  if nullif(rid,'') is null or exists(select 1 from public.stock_activity where movement_id=p_movement and product_code=sku and client_request_id is distinct from rid) then raise exception 'Borrow request link mismatch';end if;
  -- Preserve explicit single-date legacy rows and the full existing expiry
  -- ledger before the immutable bridge mapping is created. The old flow
  -- wrapper intentionally returns early for borrowing.
  update public.stock_activity set expiry_date=case when jsonb_array_length(parts)=1 then nullif(parts->0->>'expiryDate','unknown')::date end
   where movement_id=p_movement and product_code=sku;
  for part in select value from jsonb_array_elements(parts) loop
   line_no:=line_no+1;
   insert into public.bb_flow_expiry values(rid,line_no,p_movement,sku,case when p_receipt then null else scope_v2 end,case when p_receipt then scope_v2 else null end,
    nullif(part->>'expiryDate','unknown')::date,(part->>'qty')::numeric,actor,p_borrow);
  end loop;
  g:=jsonb_build_array('borrow',p_movement,sku)::text;
  insert into bb_inventory_v2.bridge_group values(g,p_movement,case when p_receipt then 'CUSTOMER_BORROW' else 'CUSTOMER_BORROW_CLEAR' end,sku,p_day,b.location_code,actor,q);
  insert into bb_inventory_v2.bridge_row select transaction_id,g,from_bucket,to_bucket,qty from public.stock_activity where movement_id=p_movement and product_code=sku;
  if p_receipt then
   if bi.borrowed_qty<>q or bi.cleared_qty<>0 then raise exception 'Borrow header quantity mismatch';end if;
   basis:=bb_inventory_v2.borrow_basis(sku,q);used:=0;cum:=0;
   if (select round(sum(line_value),2) from public.stock_activity where movement_id=p_movement and product_code=sku) is distinct from round(basis,2) then raise exception 'Borrow legacy cost mismatch';end if;
   for part in select value from jsonb_array_elements(parts) loop
    n:=n+1;take:=(part->>'qty')::numeric;d:=(part->>'expiryDate')::date;cum:=cum+take;
    part_basis:=round(basis*cum/q,6)-used;
    doc:=jsonb_build_array('borrow',p_borrow,sku,n)::text;
    actual:=bb_inventory_v2.open_borrow(doc,p_day,actor::text,sku,scope_v2,d,take,part_basis,p_borrow);
    used:=used+actual;
    insert into bb_inventory_v2.bridge_event select source_event,g from bb_inventory_v2.obligation where obligation_id=doc;
   end loop;
   if used<>basis then raise exception 'Borrow acquisition value mismatch';end if;
   actual:=basis;variance:=0;
  else
   select coalesce(sum(o.qty),0),coalesce(sum(v.remaining_qty),0) into received_qty,prior_claim_qty
   from bb_inventory_v2.obligation o join bb_inventory_v2.open_obligations v using(obligation_id) where o.source_ref=p_borrow and o.kind='BORROW' and o.product_code=sku;
   if received_qty is distinct from bi.borrowed_qty or prior_claim_qty is distinct from bi.borrowed_qty-bi.cleared_qty+q then raise exception 'Borrow requires reconciled opening obligation';end if;
   actual:=0;basis:=0;
   for part in select value from jsonb_array_elements(parts) loop
    d:=nullif(part->>'expiryDate','unknown')::date;rem:=(part->>'qty')::numeric;
    for claim in select o.* from bb_inventory_v2.obligation o join bb_inventory_v2.advanced_document a on a.document_id=o.obligation_id
      where o.source_ref=p_borrow and o.kind='BORROW' and o.product_code=sku order by a.business_date,o.obligation_id
    loop
     exit when rem=0;
     select remaining_qty into claim_qty from bb_inventory_v2.open_obligations where obligation_id=claim.obligation_id;
     take:=least(rem,claim_qty);if take<=0 then continue;end if;
     n:=n+1;doc:=jsonb_build_array('borrow-return',p_movement,sku,n)::text;
     actual:=actual+bb_inventory_v2.return_borrow(doc,claim.obligation_id,p_day,actor::text,scope_v2,d,take);
     select basis_usd into part_basis from bb_inventory_v2.obligation_settlement where document_id=doc;
     basis:=basis+part_basis;
     insert into bb_inventory_v2.bridge_event select event_id,g from bb_inventory_v2.obligation_settlement where document_id=doc;
     rem:=rem-take;
    end loop;
    if rem<>0 then raise exception 'Borrow return exceeds unsettled obligation';end if;
   end loop;
   variance:=actual-basis;
  end if;
  total_basis:=total_basis+basis;total_actual:=total_actual+actual;
  details:=details||jsonb_build_array(jsonb_build_object('productCode',sku,'qty',q,'obligationBasisUsd',basis,'inventoryCarryingValueUsd',actual,'settlementDifferenceUsd',variance,'expiryParts',parts));
 end loop;
 return jsonb_build_object('inventoryCostVersion',2,'obligationBasisUsd',total_basis,'inventoryCarryingValueUsd',total_actual,'settlementDifferenceUsd',total_actual-total_basis,'costLines',details);
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
