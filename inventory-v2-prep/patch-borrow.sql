-- Exact catalog snapshots: existing authorizers retained, private atomic
-- accounting bridge runs before success is recorded. Candidate only.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_save_customer_borrow(jsonb)'::regprocedure); old_d text;
begin
 if md5(d)<>'1e88c647bee743a0a4efe33098b74828' then raise exception 'Legacy borrow definition changed';end if;
 old_d:=d;
 d:=replace(d,'  v_seen text[]:=array[]::text[];',$new$  v_seen text[]:=array[]::text[];
  v_v2 boolean:=(select enabled from bb_inventory_v2.control where singleton); v_basis numeric;v_cost_result jsonb;$new$);
 if d=old_d then raise exception 'Borrow declaration anchor missing';end if;
 old_d:=d;
 d:=replace(d,'  if v_request_id is null then',$new$  if v_v2 and v_request_id is null then raise exception 'Unified borrowing requires request ID';end if;
  if v_request_id is null then$new$);
 if d=old_d then raise exception 'Borrow request ID anchor missing';end if;
 old_d:=d;
 d:=replace(d,'  if found then',$new$  if found then
    if v_v2 and (v_existing.created_by is distinct from auth.uid() or v_existing.response_payload->>'requestFingerprint' is distinct from md5(p_payload::text)
     or v_existing.response_payload->>'movementType' is distinct from 'CUSTOMER_BORROW') then raise exception 'Borrow request ID reused';end if;
$new$);
 if d=old_d then raise exception 'Borrow retry anchor missing';end if;
 old_d:=d;
 d:=replace(d,'  -- Validate every line before writing anything.',$new$  if v_v2 then perform bb_inventory_v2.validate_borrow_plan(v_items,true);end if;
  -- Validate every line before writing anything.$new$);
 if d=old_d then raise exception 'Borrow validation anchor missing';end if;
 old_d:=d;
 d:=replace(d,'    v_cost:=public.bb_stock_borrow_cost_basis_internal(v_product.product_code);',$new$    if v_v2 then
      v_basis:=bb_inventory_v2.borrow_basis(v_product.product_code,v_qty);
      v_cost:=v_basis/v_qty;
    else v_cost:=public.bb_stock_borrow_cost_basis_internal(v_product.product_code);end if;$new$);
 if d=old_d then raise exception 'Borrow basis anchor missing';end if;
 old_d:=d;
 d:=replace(d,'    if v_cost<=0 then','    if not v_v2 and v_cost<=0 then');
 if d=old_d then raise exception 'Borrow zero cost anchor missing';end if;
 old_d:=d;
 d:=replace(d,'  update public.stock_customer_borrows',$new$  if v_v2 then
    v_cost_result:=bb_inventory_v2.post_legacy_borrow(v_movement_id,v_borrow_id,v_batch_id,v_activity_date,v_items,true);
  end if;
  update public.stock_customer_borrows$new$);
 if d=old_d then raise exception 'Borrow accounting anchor missing';end if;
 old_d:=d;
 d:=replace(d,'  insert into public.stock_movement_requests(',$new$  if v_v2 then
    v_response:=v_response||v_cost_result||jsonb_build_object('requestFingerprint',md5(p_payload::text));
  end if;
  insert into public.stock_movement_requests($new$);
 if d=old_d then raise exception 'Borrow response anchor missing';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_clear_customer_borrow(jsonb)'::regprocedure); old_d text;
begin
 if md5(d)<>'9b3282cda70941ec133f4b7542601713' then raise exception 'Legacy borrow clearance definition changed';end if;
 old_d:=d;
 d:=replace(d,'  v_seen text[]:=array[]::text[];',$new$  v_seen text[]:=array[]::text[];
  v_v2 boolean:=(select enabled from bb_inventory_v2.control where singleton);v_cost_result jsonb;$new$);
 if d=old_d then raise exception 'Borrow return declaration anchor missing';end if;
 old_d:=d;
 d:=replace(d,'  if v_request_id is null then',$new$  if v_v2 and v_request_id is null then raise exception 'Unified borrowing requires request ID';end if;
  if v_request_id is null then$new$);
 if d=old_d then raise exception 'Borrow request ID anchor missing';end if;
 old_d:=d;
 d:=replace(d,'  if found then',$new$  if found then
    if v_v2 and (v_existing.created_by is distinct from auth.uid() or v_existing.response_payload->>'requestFingerprint' is distinct from md5(p_payload::text)
     or v_existing.response_payload->>'movementType' is distinct from 'CUSTOMER_BORROW_CLEAR') then raise exception 'Borrow return request ID reused';end if;
$new$);
 if d=old_d then raise exception 'Borrow return retry anchor missing';end if;
 old_d:=d;
 d:=replace(d,'  -- Validate before writing.',$new$  if v_v2 then perform bb_inventory_v2.validate_borrow_plan(v_items,false);end if;
  -- Validate before writing.$new$);
 if d=old_d then raise exception 'Borrow return validation anchor missing';end if;
 old_d:=d;
 d:=replace(d,'  update public.stock_customer_borrow_clearances',$new$  if v_v2 then
    v_cost_result:=bb_inventory_v2.post_legacy_borrow(v_movement_id,v_borrow_id,v_batch_id,v_activity_date,v_items,false);
  end if;
  update public.stock_customer_borrow_clearances$new$);
 if d=old_d then raise exception 'Borrow return accounting anchor missing';end if;
 old_d:=d;
 d:=replace(d,'  insert into public.stock_movement_requests(',$new$  if v_v2 then
    v_response:=v_response||v_cost_result||jsonb_build_object('requestFingerprint',md5(p_payload::text));
  end if;
  insert into public.stock_movement_requests($new$);
 if d=old_d then raise exception 'Borrow return response anchor missing';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_borrow_cost_basis_internal(text)'::regprocedure);old_d text;
begin
 if md5(d)<>'44ca0e96da8ee5ae74a57a5495ab23e6' then raise exception 'Legacy borrow cost lookup definition changed';end if;
 old_d:=d;
 d:=replace(d,'  v_cost:=public.bb_stock_average_cost_internal(p_product_code);',$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    select round(value_usd/qty,6) into v_cost from bb_inventory_v2.pool where product_code=p_product_code and pool_key='GOOD' and qty>0;
    return v_cost;
  end if;
  v_cost:=public.bb_stock_average_cost_internal(p_product_code);$new$);
 if d=old_d then raise exception 'Borrow average lookup anchor missing';end if;
 execute d;
end $patch$;
commit;
