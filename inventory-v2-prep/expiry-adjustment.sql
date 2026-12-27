-- Isolated V2 expiry-only adjustment; no synthetic stock purchase or sale.
begin;
create function bb_inventory_v2.adjust_expiry(p jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare actor uuid:=auth.uid(); rid text:=nullif(btrim(p->>'requestId'),''); code text:=nullif(btrim(p->>'productCode'),'');
 scope text:=p->>'scope'; loc text; day date:=(now() at time zone 'Asia/Phnom_Penh')::date;
 old_date date; new_date date; q numeric; why text:=nullif(btrim(p->>'reason'),'');
 old_req public.stock_movement_requests%rowtype; b public.stock_batches%rowtype;
 before_pool bb_inventory_v2.pool%rowtype; after_pool bb_inventory_v2.pool%rowtype;e bb_inventory_v2.event%rowtype;
 old_qty numeric;new_qty numeric; response jsonb;rev text;aid bigint; staff_id text;
begin
 if actor is null or public.bb_is_active_user() is not true or public.bb_is_admin() is not true or public.bb_stock_keyin_route_access('create') is not true then raise exception 'Admin expiry adjustment access required';end if;
 if (select enabled from bb_inventory_v2.control where singleton) is not true then raise exception 'Expiry adjustment requires Inventory V2';end if;
 if rid is null or code is null or why is null or length(why)>500 or coalesce(scope,'') !~ '^[WB]:.+$' then raise exception 'Product, scope, unique request and correction reason are required';end if;
 if left(scope,2)='W:' then
  loc:=substr(scope,3);
  -- Legacy technical warehouse compatibility is company-wide; only the
  -- reconciled default warehouse is supported until multi-warehouse migration.
  if loc is distinct from public.bb_stock_default_warehouse_internal() then raise exception 'Warehouse expiry adjustment requires reconciled default warehouse';end if;
 elsif left(scope,2)='B:' then
  select * into b from public.stock_batches where batch_id=substr(scope,3) for update;
  if not found or upper(coalesce(b.status,''))<>'OPEN' then raise exception 'Open batch required';end if;
  loc:=b.location_code;
 end if;
 if public.bb_has_location_access(loc) is not true or not exists(select 1 from public.locations where location_code=loc and active) then raise exception 'Expiry adjustment location access denied';end if;
 staff_id:=public.bb_actor_staff_id();
 if nullif(staff_id,'') is null then raise exception 'Signed-in inventory controller required';end if;
 select * into old_req from public.stock_movement_requests where request_id=rid;
 if found then
  if old_req.created_by is distinct from actor or old_req.response_payload->>'expiryFingerprint' is distinct from md5(p::text) then raise exception 'Expiry adjustment request reused';end if;
  return old_req.response_payload||jsonb_build_object('duplicate',true);
 end if;
 if not exists(select 1 from public.products where product_code=code and coalesce(track_stock,true) and upper(coalesce(item_type,'PRODUCT'))='PRODUCT') then raise exception 'Tracked product required';end if;
 if coalesce(p->>'qty','') !~ '^[0-9]+([.][0-9]+)?$' then raise exception 'Invalid expiry quantity';end if;
 q:=(p->>'qty')::numeric;
 if q<=0 or q<>round(q,4) then raise exception 'Invalid expiry quantity';end if;
 if coalesce(p->>'fromExpiry','')='' or coalesce(p->>'toExpiry','')='' or p->>'toExpiry'='unknown' then raise exception 'Actual printed destination expiry is required';end if;
 old_date:=nullif(p->>'fromExpiry','unknown')::date;new_date:=(p->>'toExpiry')::date;
 if not isfinite(new_date) or new_date::text<>p->>'toExpiry' or (old_date is not null and (not isfinite(old_date) or old_date::text<>p->>'fromExpiry')) or old_date is not distinct from new_date then raise exception 'Choose two distinct valid expiry dates';end if;
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||code,0));
 select * into strict before_pool from bb_inventory_v2.pool where product_code=code and pool_key='GOOD' for update;
 -- Re-use the canonical scope reader, which verifies technical counters.
 perform bb_inventory_v2.scope_plan(scope);
 old_qty:=coalesce((select qty from bb_inventory_v2.lot where product_code=code and pool_key='GOOD' and scope_key=scope and expiry_key=coalesce(old_date,'infinity'::date)),0);
 new_qty:=coalesce((select qty from bb_inventory_v2.lot where product_code=code and pool_key='GOOD' and scope_key=scope and expiry_key=new_date),0);
 if old_qty<q then raise exception 'Available expiry quantity changed; refresh stock';end if;
 e:=bb_inventory_v2.post('expiry-correction:'||rid,'EXPIRY_ADJUST',code,day,actor::text,rid,q,scope,scope,old_date,new_date);
 select * into strict after_pool from bb_inventory_v2.pool where product_code=code and pool_key='GOOD';
 if to_jsonb(before_pool)<>to_jsonb(after_pool) or e.cogs_usd<>0 or e.expense_usd<>0 then raise exception 'Expiry correction changed inventory value or cost';end if;
 insert into public.bb_audit_log(actor_user_id,actor_staff_id,module,action,record_type,record_id,reference_no,reason,before_state,after_state,metadata)
 values(actor,staff_id,'Stock Management','EXPIRY_CORRECTION','inventory_expiry',code,rid,why,
 jsonb_build_object('scope',scope,'fromExpiry',coalesce(old_date::text,'unknown'),'fromQty',old_qty,'toExpiry',new_date,'toQty',new_qty,'poolQty',before_pool.qty,'poolValue',before_pool.value_usd),
 jsonb_build_object('scope',scope,'fromExpiry',coalesce(old_date::text,'unknown'),'fromQty',old_qty-q,'toExpiry',new_date,'toQty',new_qty+q,'poolQty',after_pool.qty,'poolValue',after_pool.value_usd),
 jsonb_build_object('inventoryCostVersion',2,'eventId',e.event_id)) returning audit_id into aid;
 rev:=public.bb_stock_touch_revision_internal();
 response:=jsonb_build_object('success',true,'requestId',rid,'eventId',e.event_id,'auditId',aid,'revision',rev,'expiryFingerprint',md5(p::text),'fromQty',old_qty-q,'toQty',new_qty+q,'inventoryCostVersion',2);
 insert into public.stock_movement_requests(request_id,movement_id,response_payload,created_by) values(rid,e.event_id,response,actor);
 return response;
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
