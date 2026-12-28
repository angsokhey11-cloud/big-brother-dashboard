-- Empty rehearsal only, never production.
begin;
do $$begin if exists(select from auth.users) or exists(select from public.stock_activity) or exists(select from public.products) then raise exception 'Isolated empty rehearsal only';end if;end $$;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
insert into public.departments(department_code,department_name) values('IV2-DEP','Synthetic test');
insert into public.staff(staff_id,staff_name,staff_code,department_code) values('IV2-ST','Synthetic test','IV2-ST','IV2-DEP');
insert into public.app_user_allowlist(email,role) values('swaptest@example.invalid','admin');
insert into auth.users(id,email) values(auth.uid(),'swaptest@example.invalid');
update public.app_users set staff_id='IV2-ST' where user_id=auth.uid();
insert into public.app_user_module_access(user_id,module_key,can_view,can_create,can_edit,can_approve) values(auth.uid(),'Stock Management',true,true,true,true) on conflict(user_id,module_key) do update set can_view=true,can_create=true;
insert into public.locations(location_code,location_name) values('PP-01','Synthetic warehouse');
insert into public.app_user_location_access(user_id,location_code) values(auth.uid(),'PP-01');
insert into public.stock_cutover_state(state_id,ready,default_warehouse_location_code) values('MAIN',true,'PP-01');
insert into public.products(product_code,product_name,unit) select x,x,'bottle' from unnest(array['A','B','C','D','E','F']) x;
insert into public.product_groups(group_code,group_name) values('G1','Group 1'),('G2','Group 2');
insert into public.product_group_mapping(product_code,group_code,use_group) values('A','G1',true),('B','G1',true),('C','G2',true),('D','G1',true),('E','G1',true);
insert into public.stock_activity(transaction_id,activity_date,product_code,qty,location_code,to_location_code,movement_id,movement_type,from_bucket,to_bucket,unit_cost,line_value,expiry_date,source_created_at) 
select 'TRX-00000'||i,'2026-11-20',x,10,'PP-01','PP-01','STK-00000'||i,'PURCHASE','EXTERNAL','WAREHOUSE_GOOD',c,10*c,'2027-02-01',now() from (values(1,'A',2::numeric),(2,'B',2),(3,'C',2),(4,'D',3)) v(i,x,c);
set constraints all immediate;set constraints all deferred;
do $g$ begin
 if md5(pg_get_functiondef('public.bb_stock_save_adjustment(jsonb)'::regprocedure))<>'d2f8f4b06019c2b8e44b48ee75a82498' or md5(pg_get_functiondef('bb_inventory_v2.post_swap(text,date,text,text,jsonb,jsonb)'::regprocedure))<>'039bc1b5bd800a220b6a1875bf96fba0' or md5(pg_get_functiondef('public.bb_stock_adjustment_snapshot(text)'::regprocedure))<>'488ceeeebc4688815706bfa6be61cdd5' then raise exception 'Swap source drift';end if;
 if (select enabled from bb_inventory_v2.control where singleton) is distinct from false then raise exception 'V2 must remain disabled';end if;
end $g$;
-- Approved rule: one active product group, same known positive cost at engine precision.
-- Empty destination may use uniform verified purchase receipt history only.
create or replace function bb_inventory_v2.swap_basis(p_code text,p_v2 boolean)
returns jsonb language plpgsql stable set search_path='' as $f$
declare g text; n int; q numeric; v numeric; c numeric; mn numeric; mx numeric; bad int; cnt int;
begin
 select min(m.group_code),count(*) into g,n from public.product_group_mapping m join public.product_groups pg using(group_code)
 join public.products pr using(product_code)
 where m.product_code=p_code and m.use_group is true and lower(coalesce(m.status,''))='active' and pg.active is true
 and coalesce(pr.active,true) and coalesce(pr.track_stock,true) and upper(coalesce(pr.item_type,'PRODUCT'))='PRODUCT';
 if n<>1 then return jsonb_build_object('groupCode',null,'cost',null,'source','NO_ACTIVE_GROUP');end if;
 if p_v2 then
  select coalesce(p.qty,0),p.value_usd into q,v from bb_inventory_v2.pool p where p.product_code=p_code and p.pool_key='GOOD';
  q:=coalesce(q,0);
  if q>0 then c:=round(v/q,6);end if;
 else
  select coalesce(sum(case when upper(coalesce(to_bucket,'')) in ('WAREHOUSE_GOOD','BATCH_PENDING') then qty else 0 end-case when upper(coalesce(from_bucket,'')) in ('WAREHOUSE_GOOD','BATCH_PENDING') then qty else 0 end),0) into q
  from public.stock_activity where product_code=p_code;
  if q>0 then c:=round(public.bb_stock_average_cost_internal(p_code),4);end if;
 end if;
 if q>0 then return jsonb_build_object('groupCode',g,'cost',case when c>0 then c end,'source','CURRENT_CARRYING_COST','qty',q);end if;
 if q<0 or coalesce(v,0)<>0 then return jsonb_build_object('groupCode',g,'cost',null,'source','INVALID_BALANCE','qty',q);end if;
 select count(*),min(unit_cost),max(unit_cost),count(*) filter(where coalesce(unit_cost,0)<=0 or coalesce(line_value,0)<=0 or qty<=0)
 into cnt,mn,mx,bad from public.stock_activity where product_code=p_code and movement_type='PURCHASE' and from_bucket='EXTERNAL' and to_bucket='WAREHOUSE_GOOD';
 if cnt>0 and bad=0 and mn=mx and mn>0 then c:=round(mn,case when p_v2 then 6 else 4 end);end if;
 return jsonb_build_object('groupCode',g,'cost',c,'source',case when c>0 then 'UNIFORM_PURCHASE_HISTORY' else 'UNKNOWN_COST' end,'qty',q);
end $f$;
revoke all on function bb_inventory_v2.swap_basis(text,boolean) from public,anon,authenticated,service_role;
create or replace function bb_inventory_v2.validate_swap_basis(p_items jsonb,p_v2 boolean)
returns void language plpgsql set search_path='' as $f$
declare i jsonb; b jsonb; g text; code text; first_group text; rate numeric; first_rate numeric; direction text; q numeric; out_qty numeric:=0; in_qty numeric:=0; outs text[]:='{}'; ins text[]:='{}'; 
begin
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)<2 then raise exception 'Invalid Stock Swap plan';end if;
 -- Hold mapping stable until posting completes.
 lock table public.product_groups,public.product_group_mapping in share mode;
 for i in select value from jsonb_array_elements(p_items) loop
  code:=nullif(btrim(i->>'productCode'),'');direction:=upper(btrim(i->>'direction'));q:=(i->>'qty')::numeric;
  if direction='INCREASE' then direction:='IN';elsif direction='DECREASE' then direction:='OUT';end if;
  if code is null or direction is null or direction not in ('IN','OUT') or q is null or q<=0 or q<>round(q,case when p_v2 then 6 else 4 end) then raise exception 'Invalid swap SKU, direction or quantity';end if;
  b:=bb_inventory_v2.swap_basis(code,p_v2);g:=b->>'groupCode';rate:=(b->>'cost')::numeric;
  if g is null then raise exception 'Stock Swap requires an active product group: %',code;end if;
  if rate is null or rate<=0 then raise exception 'Stock Swap requires a known positive cost: %',code;end if;
  if direction='OUT' and b->>'source'<>'CURRENT_CARRYING_COST' then raise exception 'Stock Swap OUT requires known carrying cost: %',code;end if;
  if first_group is null then first_group:=g;first_rate:=rate;end if;
  if g<>first_group then raise exception 'Stock Swap requires the same product group: %',code;end if;
  if rate<>first_rate then raise exception 'Stock Swap costs must match: % has %, expected %',code,rate,first_rate;end if;
  if direction='OUT' then outs:=array_append(outs,code);out_qty:=out_qty+q;
  else ins:=array_append(ins,code);in_qty:=in_qty+q;end if;
 end loop;
 if outs&&ins then raise exception 'Same SKU cannot be both OUT and IN';end if;
 if out_qty<=0 or in_qty<=0 or out_qty<>in_qty then raise exception 'Stock Swap OUT and IN quantities must match exactly';end if;
end $f$;
revoke all on function bb_inventory_v2.validate_swap_basis(jsonb,boolean) from public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.bb_stock_save_adjustment(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_request_id text := nullif(trim(coalesce(p_payload->>'requestId','')),'');
  v_existing public.stock_movement_requests%rowtype;
  v_activity_date date := coalesce(nullif(p_payload->>'activityDate','')::date,current_date);
  v_location_code text := nullif(trim(coalesce(p_payload->>'locationCode','')),'');
  v_location_name text;
  v_controller_id text := nullif(trim(coalesce(p_payload->>'inventoryControllerStaffId','')),'');
  v_controller_name text;
  v_reference_no text := nullif(trim(coalesce(p_payload->>'referenceNo','')),'');
  v_reason_code text := upper(trim(coalesce(p_payload->>'reasonCode','')));
  v_reason_name text := nullif(trim(coalesce(p_payload->>'reasonName','')),'');
  v_note text := nullif(trim(coalesce(p_payload->>'note','')),'');
  v_items jsonb := coalesce(p_payload->'items','[]'::jsonb);
  v_item jsonb;
  v_product public.products%rowtype;
  v_direction text;
  v_qty numeric;
  v_purchased numeric;
  v_zero numeric;
  v_before numeric;
  v_after numeric;
  v_avg numeric;
  v_transfer_cost numeric := null;
  v_total_out_value numeric := 0;
  v_booked_out_value numeric := 0;
  v_booked_in_value numeric := 0;
  v_line_cost numeric;
  v_line_value numeric;
  v_remaining_in numeric := 0;
  v_out_costs jsonb := '{}'::jsonb;
  v_total_out numeric := 0;
  v_total_in numeric := 0;
  v_movement_id text;
  v_transaction_id text;
  v_revision text;
  v_lines jsonb := '[]'::jsonb;
  v_deltas jsonb := '[]'::jsonb;
  v_response jsonb;
  v_seen text[] := array[]::text[];
  v_value_impact numeric;
begin
  if not public.bb_is_active_user() or not public.bb_stock_keyin_route_access('create') then
    raise exception 'Stock Management create access denied';
  end if;

  if not public.bb_stock_ready_internal() then
    raise exception 'Stock Supabase cutover is not ready yet';
  end if;

  perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
  if p_payload->>'adjustmentType'='COUNT' then
    return bb_inventory_v2.adjust_count(p_payload);
  end if;
  if p_payload->>'adjustmentType'='EXPIRY' then
    return bb_inventory_v2.adjust_expiry(p_payload);
  end if;

  if (select enabled from bb_inventory_v2.control where singleton) and v_request_id is null then raise exception 'Unified adjustment requires request ID';end if;
  if v_request_id is null then
    v_request_id := 'STKSWAPREQ-'||
      to_char(clock_timestamp() at time zone 'Asia/Phnom_Penh','YYYYMMDDHH24MISSMS')||
      '-'||substr(md5(random()::text),1,6);
  end if;

  select * into v_existing
  from public.stock_movement_requests
  where request_id=v_request_id;

  if found then
    if (select enabled from bb_inventory_v2.control where singleton) and
      (v_existing.created_by is distinct from auth.uid() or v_existing.response_payload->>'requestFingerprint' is distinct from md5(p_payload::text))
    then raise exception 'Stock swap request ID reused with different data or actor';end if;
    return v_existing.response_payload||
      jsonb_build_object('duplicate',true,'requestId',v_request_id);
  end if;

  if v_location_code is null then
    raise exception 'Warehouse Location is required';
  end if;

  if not exists(
    select 1 from public.locations l
    where l.location_code=v_location_code and coalesce(l.active,true)=true
  ) then
    raise exception 'Warehouse Location % is not active',v_location_code;
  end if;

  if not public.bb_has_location_access(v_location_code) then
    raise exception 'You do not have access to Warehouse Location %',v_location_code;
  end if;

  select l.location_name into v_location_name
  from public.locations l
  where l.location_code=v_location_code;

  if v_controller_id is null then
    raise exception 'Inventory Controller is required';
  end if;

  select s.staff_name into v_controller_name
  from public.staff s
  where s.staff_id=v_controller_id
    and lower(coalesce(s.status,'active'))='active';

  if not found then
    raise exception 'Inventory Controller was not found or is inactive';
  end if;

  if v_reason_code not in ('SKU_SWAP','PHYSICAL_COUNT','DATA_CORRECTION','OTHER') then
    raise exception 'Swap Adjustment Reason is required';
  end if;

  if v_reason_name is null then
    v_reason_name := case v_reason_code
      when 'SKU_SWAP' then 'SKU / Product Correction'
      when 'PHYSICAL_COUNT' then 'Physical Count Reclassification'
      when 'DATA_CORRECTION' then 'Data Entry Correction'
      else 'Other'
    end;
  end if;

  if v_reason_code='OTHER' and v_note is null then
    raise exception 'Note is required when Adjustment Reason is Other';
  end if;

  if jsonb_typeof(v_items)<>'array' or jsonb_array_length(v_items)<2 then
    raise exception 'Stock Swap requires at least one OUT product and one IN product';
  end if;

  if (select enabled from bb_inventory_v2.control where singleton) then
    return bb_inventory_v2.save_legacy_swap(p_payload,v_request_id,v_activity_date,v_location_code,coalesce(v_location_name,v_location_code),
     v_controller_id,v_controller_name,v_reason_code,v_reason_name,v_reference_no,v_note);
  end if;
  perform bb_inventory_v2.validate_swap_basis(v_items,false);
  -- Validate the complete swap before writing anything.
  for v_item in select value from jsonb_array_elements(v_items)
  loop
    if nullif(trim(coalesce(v_item->>'productCode','')),'') is null then
      raise exception 'Product Code is required';
    end if;

    if trim(v_item->>'productCode')=any(v_seen) then
      raise exception 'Product % was added more than once',v_item->>'productCode';
    end if;
    v_seen:=array_append(v_seen,trim(v_item->>'productCode'));

    select * into v_product
    from public.products
    where product_code=trim(v_item->>'productCode')
      and coalesce(active,true)=true
      and coalesce(track_stock,true)=true
      and upper(coalesce(item_type,'PRODUCT'))='PRODUCT';

    if not found then
      raise exception 'Product % was not found, inactive, or is not stock tracked',v_item->>'productCode';
    end if;

    v_direction:=upper(trim(coalesce(v_item->>'direction','')));
    if v_direction='INCREASE' then v_direction:='IN'; end if;
    if v_direction='DECREASE' then v_direction:='OUT'; end if;
    if v_direction not in ('IN','OUT') then
      raise exception '%: Swap Type must be IN or OUT',v_product.product_name;
    end if;

    v_qty:=coalesce(nullif(v_item->>'qty','')::numeric,0);
    if v_qty<=0 then
      raise exception '%: Swap Qty must be greater than 0',v_product.product_name;
    end if;

    select
      coalesce(sum(
        case
          when upper(coalesce(a.to_bucket,''))='WAREHOUSE_GOOD'
           and coalesce(a.to_location_code,a.location_code)=v_location_code
          then a.qty else 0
        end
        -
        case
          when upper(coalesce(a.from_bucket,''))='WAREHOUSE_GOOD'
           and coalesce(a.from_location_code,a.location_code)=v_location_code
          then a.qty else 0
        end
      ),0),
      coalesce(sum(
        case
          when upper(coalesce(a.to_bucket,''))='WAREHOUSE_ZERO_COST'
           and coalesce(a.to_location_code,a.location_code)=v_location_code
          then a.qty else 0
        end
        -
        case
          when upper(coalesce(a.from_bucket,''))='WAREHOUSE_ZERO_COST'
           and coalesce(a.from_location_code,a.location_code)=v_location_code
          then a.qty else 0
        end
      ),0)
    into v_purchased,v_zero
    from public.stock_activity a
    where a.product_code=v_product.product_code;

    if v_direction='OUT' then
      if v_qty>v_purchased+0.000001 then
        raise exception '%: Swap OUT Qty % exceeds Purchased Warehouse Qty %. Zero-Cost stock cannot be used by Stock Adjustment.',
          v_product.product_name,v_qty,v_purchased;
      end if;

      v_avg:=round(public.bb_stock_average_cost_internal(v_product.product_code),4);
      if v_avg<=0 then
        raise exception '%: Purchased stock has no valid cost. Fix its cost history before using Stock Swap.',v_product.product_name;
      end if;

      -- Preserve the true OUT cost of every SKU; many-to-many is valid when total quantity balances.
      v_out_costs:=v_out_costs||jsonb_build_object(v_product.product_code,v_avg);
      v_total_out_value:=v_total_out_value+(v_qty*v_avg);
      v_booked_out_value:=v_booked_out_value+round(v_qty*v_avg,2);

      v_total_out:=v_total_out+v_qty;
    else
      v_total_in:=v_total_in+v_qty;
    end if;
  end loop;

  if v_total_out<=0 or v_total_in<=0 then
    raise exception 'Stock Swap must contain both OUT and IN quantities';
  end if;

  if abs(v_total_out-v_total_in)>0.0001 then
    raise exception 'Stock Swap is not balanced. Total OUT % must equal Total IN %.',
      v_total_out,v_total_in;
  end if;

  v_transfer_cost:=round(v_total_out_value/v_total_in,4);
  if v_transfer_cost<=0 then
    raise exception 'Stock Swap could not determine a valid Purchased inventory cost';
  end if;
  v_remaining_in:=v_total_in;

  v_movement_id:=public.bb_next_prefixed_id(
    'public.stock_activity'::regclass,'movement_id','STK',6
  );

  for v_item in select value from jsonb_array_elements(v_items)
  loop
    select * into v_product
    from public.products
    where product_code=trim(v_item->>'productCode');

    v_direction:=upper(trim(coalesce(v_item->>'direction','')));
    if v_direction='INCREASE' then v_direction:='IN'; end if;
    if v_direction='DECREASE' then v_direction:='OUT'; end if;
    v_qty:=(v_item->>'qty')::numeric;

    select
      coalesce(sum(
        case
          when upper(coalesce(a.to_bucket,''))='WAREHOUSE_GOOD'
           and coalesce(a.to_location_code,a.location_code)=v_location_code
          then a.qty else 0
        end
        -
        case
          when upper(coalesce(a.from_bucket,''))='WAREHOUSE_GOOD'
           and coalesce(a.from_location_code,a.location_code)=v_location_code
          then a.qty else 0
        end
      ),0)
    into v_purchased
    from public.stock_activity a
    where a.product_code=v_product.product_code;

    v_before:=v_purchased;
    v_after:=case when v_direction='IN' then v_before+v_qty else v_before-v_qty end;
    if v_direction='OUT' then
      -- Each outgoing SKU retains its own validated weighted-average cost.
      v_line_cost:=(v_out_costs->>v_product.product_code)::numeric;
      v_line_value:=-round(v_qty*v_line_cost,2);
    else
      -- All incoming SKUs share the weighted transfer cost; assign any cent
      -- rounding remainder to the final IN line to balance posted ledger values.
      v_line_cost:=v_transfer_cost;
      v_remaining_in:=v_remaining_in-v_qty;
      if abs(v_remaining_in)<=0.0001 then
        v_line_value:=v_booked_out_value-v_booked_in_value;
      else
        v_line_value:=round(v_qty*v_total_out_value/v_total_in,2);
      end if;
      if v_line_value<0 then
        raise exception 'Stock Swap incoming value is invalid after rounding';
      end if;
      v_booked_in_value:=v_booked_in_value+v_line_value;
    end if;
    v_value_impact:=v_line_value;

    v_transaction_id:=public.bb_next_prefixed_id(
      'public.stock_activity'::regclass,'transaction_id','TRX',6
    );

    if v_direction='OUT' then
      insert into public.stock_activity(
        transaction_id,activity_date,activity_type,
        product_code,product_name_snapshot,qty,unit_snapshot,
        location_code,from_location_code,
        inventory_controller_staff_id,inventory_controller_name_snapshot,
        reference_no,note,source_created_at,movement_id,
        flow,movement_type,from_bucket,to_bucket,
        source_entity_type,source_id,source_name,
        unit_cost,line_value,location_name_snapshot,client_request_id
      ) values(
        v_transaction_id,v_activity_date,'Stock Swap Out',
        v_product.product_code,v_product.product_name,v_qty,coalesce(v_product.unit,''),
        v_location_code,v_location_code,
        v_controller_id,v_controller_name,
        v_reference_no,v_note,now(),v_movement_id,
        'OUTFLOW','STOCK_ADJUSTMENT','WAREHOUSE_GOOD','ADJUSTMENT_SWAP',
        'ADJUSTMENT_SWAP',v_reason_code,v_reason_name,
        v_line_cost,v_line_value,
        coalesce(v_location_name,v_location_code),v_request_id
      );
    else
      insert into public.stock_activity(
        transaction_id,activity_date,activity_type,
        product_code,product_name_snapshot,qty,unit_snapshot,
        location_code,to_location_code,
        inventory_controller_staff_id,inventory_controller_name_snapshot,
        reference_no,note,source_created_at,movement_id,
        flow,movement_type,from_bucket,to_bucket,
        source_entity_type,source_id,source_name,
        unit_cost,line_value,location_name_snapshot,client_request_id
      ) values(
        v_transaction_id,v_activity_date,'Stock Swap In',
        v_product.product_code,v_product.product_name,v_qty,coalesce(v_product.unit,''),
        v_location_code,v_location_code,
        v_controller_id,v_controller_name,
        v_reference_no,v_note,now(),v_movement_id,
        'INFLOW','STOCK_ADJUSTMENT','ADJUSTMENT_SWAP','WAREHOUSE_GOOD',
        'ADJUSTMENT_SWAP',v_reason_code,v_reason_name,
        v_line_cost,v_line_value,
        coalesce(v_location_name,v_location_code),v_request_id
      );
    end if;

    v_lines:=v_lines||jsonb_build_array(jsonb_build_object(
      'productCode',v_product.product_code,
      'productName',v_product.product_name,
      'unit',coalesce(v_product.unit,''),
      'direction',v_direction,
      'qty',v_qty,
      'beforeQty',v_before,
      'afterQty',v_after,
      'transferCost',v_line_cost,
      'valueImpact',v_value_impact
    ));

    v_deltas:=v_deltas||jsonb_build_array(jsonb_build_object(
      'productCode',v_product.product_code,
      'productName',v_product.product_name,
      'warehouseDelta',case when v_direction='IN' then v_qty else -v_qty end,
      'warehousePurchasedDelta',case when v_direction='IN' then v_qty else -v_qty end,
      'warehouseZeroCostDelta',0,
      'batchPendingDelta',0,
      'totalGoodDelta',case when v_direction='IN' then v_qty else -v_qty end,
      'damagedDelta',0
    ));
  end loop;

  if abs(v_booked_out_value-v_booked_in_value)>0.000001 then
    raise exception 'Stock Swap ledger value is not balanced';
  end if;
  v_revision:=public.bb_stock_touch_revision_internal();

  v_response:=jsonb_build_object(
    'success',true,
    'version','STOCK-SWAP-ADJUSTMENT-V3',
    'revision',v_revision,
    'requestId',v_request_id,
    'movementId',v_movement_id,
    'movementType','STOCK_ADJUSTMENT',
    'activityDate',v_activity_date::text,
    'locationCode',v_location_code,
    'locationName',coalesce(v_location_name,v_location_code),
    'controllerId',v_controller_id,
    'controllerName',v_controller_name,
    'reasonCode',v_reason_code,
    'reasonName',v_reason_name,
    'totalOutQty',v_total_out,
    'totalInQty',v_total_in,
    'transferCost',v_transfer_cost,
    'totalOutValue',v_booked_out_value,
    'totalInValue',v_booked_in_value,
    'inventoryValueChange',v_booked_in_value-v_booked_out_value,
    'lines',v_lines,
    'deltas',v_deltas,
    'message','Many-to-many Stock Swap saved. Quantity and posted inventory value balance; individual OUT SKU costs preserved. Zero-Cost stock untouched.'
  );

  insert into public.stock_movement_requests(
    request_id,movement_id,response_payload,created_by
  ) values(
    v_request_id,v_movement_id,v_response,auth.uid()
  );

  return v_response;
end;
$function$;
CREATE OR REPLACE FUNCTION bb_inventory_v2.post_swap(p_id text, p_day date, p_actor text, p_scope text, p_out jsonb, p_in jsonb)
 RETURNS numeric
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare req jsonb:=jsonb_build_array(p_actor,p_scope,p_out,p_in); prev numeric; o jsonb; sku text; qout numeric; qin numeric;
 total numeric:=0; used numeric:=0; cumulative numeric:=0; next_value numeric; q numeric; d date; n int:=0; e bb_inventory_v2.event%rowtype;
begin
 prev:=bb_inventory_v2.advanced_begin(p_id,'SWAP',req,p_day);if prev is not null then return prev;end if;
 if p_scope is null or p_scope not like 'W:_%' or jsonb_typeof(p_out) is distinct from 'array' or jsonb_typeof(p_in) is distinct from 'array'
 or jsonb_array_length(p_out)=0 or jsonb_array_length(p_in)=0 then raise exception 'Invalid swap plan';end if;
 for o in select value from jsonb_array_elements(p_out||p_in) loop
  q:=(o->>'qty')::numeric;
  if nullif(btrim(o->>'productCode'),'') is null or q is null or q<=0 or q<>round(q,6)
   or nullif(o->>'expiryDate','') is null then raise exception 'Swap requires explicit quantity and expiry';end if;
  d:=nullif(o->>'expiryDate','unknown')::date;
  if d is not null and not isfinite(d) then raise exception 'Invalid expiry';end if;
 end loop;
 select sum((value->>'qty')::numeric) into qout from jsonb_array_elements(p_out);
 select sum((value->>'qty')::numeric) into qin from jsonb_array_elements(p_in);
 if qout<>qin then raise exception 'Swap quantities must balance';end if;
 for sku in select distinct value->>'productCode' from jsonb_array_elements(p_out||p_in) order by 1 loop
  perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||sku,0));
 end loop;
 perform bb_inventory_v2.validate_swap_basis(
  (select jsonb_agg(value||jsonb_build_object('direction','OUT')) from jsonb_array_elements(p_out)) ||
  (select jsonb_agg(value||jsonb_build_object('direction','IN')) from jsonb_array_elements(p_in)),true);
 for o in select value from jsonb_array_elements(p_out) loop
  n:=n+1;
  e:=bb_inventory_v2.post(jsonb_build_array('advanced',p_id,n)::text,'SWAP_OUT',o->>'productCode',p_day,p_actor,p_id,(o->>'qty')::numeric,p_scope,null,nullif(o->>'expiryDate','unknown')::date);
  total:=total+e.value_usd;
 end loop;
 for o in select value from jsonb_array_elements(p_in) loop
  n:=n+1;q:=(o->>'qty')::numeric;cumulative:=cumulative+q;
  next_value:=round(total*cumulative/qin,6)-used;
  e:=bb_inventory_v2.post(jsonb_build_array('advanced',p_id,n)::text,'SWAP_IN',o->>'productCode',p_day,p_actor,p_id,q,null,p_scope,null,nullif(o->>'expiryDate','unknown')::date,next_value);
  used:=used+e.value_usd;
 end loop;
 if used<>total then raise exception 'Swap value mismatch';end if;
 insert into bb_inventory_v2.advanced_document values(p_id,'SWAP',req,p_day,total);
 return total;
end $function$;
CREATE OR REPLACE FUNCTION public.bb_stock_adjustment_snapshot(p_location_code text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_location_code text := coalesce(nullif(trim(coalesce(p_location_code,'')),''), public.bb_stock_default_warehouse_internal());
  v_location_name text;
  v_products jsonb;
  v_locations jsonb;
  v_staff jsonb;
  v_recent jsonb;
begin
  if not public.bb_is_active_user() or not public.bb_stock_keyin_route_access('view') then
    raise exception 'Stock Management access denied';
  end if;

  if not exists(
    select 1 from public.locations l
    where l.location_code=v_location_code and coalesce(l.active,true)=true
  ) then
    raise exception 'Warehouse Location % is not active',v_location_code;
  end if;

  if not public.bb_has_location_access(v_location_code) then
    raise exception 'You do not have access to Warehouse Location %',v_location_code;
  end if;

  select l.location_name into v_location_name
  from public.locations l where l.location_code=v_location_code;

  select coalesce(jsonb_agg(jsonb_build_object(
    'locationCode',l.location_code,
    'locationName',l.location_name
  ) order by l.location_code),'[]'::jsonb)
  into v_locations
  from public.locations l
  where coalesce(l.active,true)=true and public.bb_has_location_access(l.location_code);

  select coalesce(jsonb_agg(jsonb_build_object(
    'staffId',s.staff_id,
    'staffName',s.staff_name,
    'staffCode',coalesce(s.staff_code,''),
    'position',coalesce(s.position,'')
  ) order by s.staff_name,s.staff_id),'[]'::jsonb)
  into v_staff
  from public.staff s
  where lower(coalesce(s.status,'active'))='active' and (not (select enabled from bb_inventory_v2.control where singleton) or s.staff_id=public.bb_actor_staff_id());

  if (select enabled from bb_inventory_v2.control where singleton) then
   if auth.uid() is null then raise exception 'Stock Management access denied';end if;
   v_products:=bb_inventory_v2.adjustment_products(v_location_code);
  else
  with product_balances as (
    select
      p.product_code,
      p.product_name,
      coalesce(p.category,'') as category,
      coalesce(p.unit,'') as unit,
      coalesce(p.barcode,'') as barcode,
      coalesce(sum(
        case when upper(coalesce(a.to_bucket,''))='WAREHOUSE_GOOD' and coalesce(a.to_location_code,a.location_code)=v_location_code then a.qty else 0 end
        -
        case when upper(coalesce(a.from_bucket,''))='WAREHOUSE_GOOD' and coalesce(a.from_location_code,a.location_code)=v_location_code then a.qty else 0 end
      ),0)::numeric as purchased_qty,
      coalesce(sum(
        case when upper(coalesce(a.to_bucket,''))='WAREHOUSE_ZERO_COST' and coalesce(a.to_location_code,a.location_code)=v_location_code then a.qty else 0 end
        -
        case when upper(coalesce(a.from_bucket,''))='WAREHOUSE_ZERO_COST' and coalesce(a.from_location_code,a.location_code)=v_location_code then a.qty else 0 end
      ),0)::numeric as zero_cost_qty,
      public.bb_stock_average_cost_internal(p.product_code) as average_cost
    from public.products p
    left join public.stock_activity a on a.product_code=p.product_code
    where coalesce(p.active,true)=true
      and coalesce(p.track_stock,true)=true
      and upper(coalesce(p.item_type,'PRODUCT'))='PRODUCT'
    group by p.product_code,p.product_name,p.category,p.unit,p.barcode
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'productCode',b.product_code,
    'productName',b.product_name,
    'category',b.category,
    'unit',b.unit,
    'barcode',b.barcode,
    'warehousePurchased',b.purchased_qty,
    'warehouseZeroCost',b.zero_cost_qty,
    'warehousePhysical',b.purchased_qty+b.zero_cost_qty,
    'averageCost',b.average_cost,
    'stockValue',round(b.purchased_qty*b.average_cost,2)
  ) order by b.product_name,b.product_code),'[]'::jsonb)
  into v_products
  from product_balances b;
  end if;

  -- Both engines expose the exact same server-calculated swap eligibility.
  select coalesce(jsonb_agg(x.value||jsonb_build_object('swapGroupCode',b.j->>'groupCode','swapCost',b.j->'cost','swapCostSource',b.j->>'source') order by x.ord),'[]'::jsonb)
  into v_products
  from jsonb_array_elements(v_products) with ordinality x(value,ord)
  cross join lateral (select bb_inventory_v2.swap_basis(x.value->>'productCode',(select enabled from bb_inventory_v2.control where singleton)) j) b;
  with recent as (
    select
      a.movement_id,
      min(a.activity_date) as activity_date,
      max(a.created_at) as created_at,
      max(a.inventory_controller_name_snapshot) as controller_name,
      max(a.location_name_snapshot) as location_name,
      max(a.reference_no) as reference_no,
      max(a.source_name) as reason,
      count(distinct a.product_code) as product_count,
      sum(case when upper(coalesce(a.flow,''))='INFLOW' then a.qty else -a.qty end) as net_qty
    from public.stock_activity a
    where upper(coalesce(a.movement_type,''))='STOCK_ADJUSTMENT'
     and (not (select enabled from bb_inventory_v2.control where singleton) or public.bb_has_location_access(a.location_code))
    group by a.movement_id
    order by max(a.created_at) desc
    limit 12
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'movementId',r.movement_id,
    'activityDate',r.activity_date::text,
    'createdAt',to_char(r.created_at at time zone 'Asia/Phnom_Penh','YYYY-MM-DD HH24:MI:SS'),
    'controllerName',coalesce(r.controller_name,''),
    'locationName',coalesce(r.location_name,''),
    'referenceNo',coalesce(r.reference_no,''),
    'reason',coalesce(r.reason,''),
    'productCount',r.product_count,
    'netQty',r.net_qty
  ) order by r.created_at desc),'[]'::jsonb)
  into v_recent
  from recent r;

  return jsonb_build_object(
    'success',true,'inventoryCostVersion',case when (select enabled from bb_inventory_v2.control where singleton) then 2 else 1 end,
    'canAdjustExpiry',(select enabled from bb_inventory_v2.control where singleton) and public.bb_is_admin() and public.bb_stock_keyin_route_access('create'),
    'locationCode',v_location_code,
    'locationName',coalesce(v_location_name,v_location_code),
    'locations',v_locations,
    'staff',v_staff,
    'products',v_products,
    'recent',v_recent,
    'generatedAt',to_char(now() at time zone 'Asia/Phnom_Penh','YYYY-MM-DD HH24:MI:SS')
  );
end;
$function$;
do $t$ declare p jsonb:='{"requestId":"LEGACY-TEST","activityDate":"2026-11-25","locationCode":"PP-01","inventoryControllerStaffId":"IV2-ST","reasonCode":"SKU_SWAP","items":[{"productCode":"A","direction":"OUT","qty":2},{"productCode":"B","direction":"IN","qty":2}]}'; a jsonb; k text; n int; j jsonb;
begin
 n:=(select count(*) from public.stock_activity);
 for k in select unnest(array['C','D','E','F']) loop
  begin
   perform public.bb_stock_save_adjustment(jsonb_set(p,'{items,1,productCode}',to_jsonb(k)));
   raise exception 'MISSED invalid %',k;
  exception when others then if sqlerrm not like 'Stock Swap %' then raise; end if;end;
 end loop;
 begin perform public.bb_stock_save_adjustment(jsonb_set(p,'{items,1,qty}','1'));raise exception 'MISSED qty';exception when others then if sqlerrm not like 'Stock Swap OUT and IN quantities%' then raise;end if;end;
 if (select count(*) from public.stock_activity)<>n then raise exception 'Rejected legacy swap changed ledger';end if;
 j:=public.bb_stock_adjustment_snapshot('PP-01');if not exists(select from jsonb_array_elements(j->'products') x where x->>'productCode'='B' and x->>'swapGroupCode'='G1' and (x->>'swapCost')::numeric=2) then raise exception 'Snapshot missing eligibility';end if;
 a:=public.bb_stock_save_adjustment(p);if (a->>'inventoryValueChange')::numeric<>0 or (a->>'totalOutQty')::numeric<>2 then raise exception 'Legacy valid swap failed %',a;end if;
end $t$;
set constraints all immediate;set constraints all deferred;
select bb_inventory_v2.seed_opening('2026-12-01','SWAP-GROUP-TEST','[{"product_code":"A","pool_key":"GOOD","qty":8,"value_usd":16},{"product_code":"B","pool_key":"GOOD","qty":12,"value_usd":24},{"product_code":"C","pool_key":"GOOD","qty":10,"value_usd":20},{"product_code":"D","pool_key":"GOOD","qty":10,"value_usd":30}]','[{"product_code":"A","pool_key":"GOOD","scope_key":"W:PP-01","expiry_date":"2027-02-01","qty":8},{"product_code":"B","pool_key":"GOOD","scope_key":"W:PP-01","expiry_date":"2027-02-01","qty":12},{"product_code":"C","pool_key":"GOOD","scope_key":"W:PP-01","expiry_date":"2027-02-01","qty":10},{"product_code":"D","pool_key":"GOOD","scope_key":"W:PP-01","expiry_date":"2027-02-01","qty":10}]');
update bb_inventory_v2.control set enabled=true where singleton;
do $t$ declare p jsonb:='{"requestId":"V2-TEST","activityDate":"2026-12-02","locationCode":"PP-01","inventoryControllerStaffId":"IV2-ST","reasonCode":"SKU_SWAP","items":[{"productCode":"A","direction":"OUT","qty":2,"expiryParts":[{"expiryDate":"2027-02-01","qty":2}]},{"productCode":"B","direction":"IN","qty":2,"expiryParts":[{"expiryDate":"2027-02-01","qty":2}]}]}'; k text; n int; r jsonb;
begin
 n:=(select count(*) from public.stock_activity);
 for k in select unnest(array['C','D','E','F']) loop
  begin perform public.bb_stock_save_adjustment(jsonb_set(p,'{items,1,productCode}',to_jsonb(k)));raise exception 'MISSED invalid %',k;exception when others then if sqlerrm not like 'Stock Swap %' then raise;end if;end;
 end loop;
 if (select count(*) from public.stock_activity)<>n or exists(select from bb_inventory_v2.event) then raise exception 'Rejected V2 swap wrote ledger';end if;
 r:=public.bb_stock_save_adjustment(p);if (r->>'carryingValueUsd')::numeric<>4 or (r->>'inventoryValueChange')::numeric<>0 then raise exception 'V2 valid swap failed %',r;end if;
 if (select qty from bb_inventory_v2.lot where product_code='A' and scope_key='W:PP-01' and expiry_key='2027-02-01')<>6 then raise exception 'Expiry source mismatch';end if;
 if (select qty from bb_inventory_v2.lot where product_code='B' and scope_key='W:PP-01' and expiry_key='2027-02-01')<>14 then raise exception 'Expiry target mismatch';end if;
 if (select sum(value_usd) from bb_inventory_v2.pool)<>90 then raise exception 'Value not preserved';end if;
 if (public.bb_stock_save_adjustment(p)->>'duplicate')::boolean is not true then raise exception 'Retry failed';end if;
end $t$;
set constraints all immediate;
select bb_inventory_v2.assert_balanced();
select 'PASS legacy and V2 actual swap RPC, group, exact quantity, unknown/unequal cost, snapshot, rollback, V2 expiry and replay' result;

rollback;
