CREATE OR REPLACE FUNCTION public.bb_flow_save(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 t text:=p_payload->>'movementType'; typ text:=p_payload->>'clearanceType';
 rid text:=nullif(trim(p_payload->>'requestId'),''); live_lots jsonb; shortage text; ctx jsonb; r jsonb; m text; doc text; prev public.stock_movement_requests%rowtype;
 wh text:=coalesce(nullif(p_payload->>'warehouseLocationCode',''),'PP-01'); v_src text; v_dst text; manual boolean:=false;
 x jsonb; part jsonb; code text; total numeric; dt date; n int:=0; note_in text:=nullif(trim(p_payload->>'note'),'');
begin
 ctx:=public.bb_flow_context('');
 if rid is null or rid='opening' or public.bb_stock_ready_internal() is not true then raise exception 'Stock request unavailable';end if;
 perform pg_advisory_xact_lock(hashtext('bb_flow_post_v1'));
 select * into prev from public.stock_movement_requests where request_id=rid;
 if found then
 if prev.created_by is distinct from auth.uid() then raise exception 'Request identity mismatch';end if;
 return prev.response_payload||jsonb_build_object('duplicate',true);
 end if;
 p_payload:=p_payload||jsonb_build_object('inventoryControllerStaffId',ctx->>'staffId','inventoryControllerName',ctx->>'staffName');
 if t in ('CUSTOMER_BORROW','CUSTOMER_BORROW_CLEAR') then return public.bb_stock_save_movement(p_payload); end if;
 if t in ('PURCHASE','RECEIVE_FROM_CLIENT','DAMAGE_EXCHANGE_RECEIVE') then v_dst:='W:'||wh;
 elsif t='BACK_SALE' then v_src:='B:'||(p_payload->>'batchId');v_dst:='W:'||wh;
 elsif t='STOCK_DAMAGE' then
 v_dst:='D:'||wh;
 if p_payload->>'damageSource'='BATCH' then
 manual:=coalesce(p_payload->>'damageEntry','')='manual';
 if manual then v_src:='B:'||(p_payload->>'batchId');end if;
 else v_src:='W:'||wh; end if;
 elsif t='DAMAGE_CLEAR' then v_src:='D:'||wh;
 if typ='EXCHANGE_FOR_GOOD_PRODUCTS' then doc:='EX-'||to_char(nextval('public.bb_flow_ex_seq'),'FM000000000');p_payload:=p_payload||jsonb_build_object('exchangeDocumentNo',doc);
 elsif typ='CLIENT_BUY_BACK' then doc:='RTS-'||to_char(nextval('public.bb_flow_rts_seq'),'FM000000000');p_payload:=p_payload||jsonb_build_object('recoveryDocumentNo',doc);end if;
 elsif t='STAFF_ALLOWANCE' then v_src:='W:'||wh;
 elsif t in ('BATCH_STOCK','BATCH_TRANSFER') then
 v_src:=case when t='BATCH_TRANSFER' or p_payload->>'stockSource'='OPEN_BATCH' then 'B:'||(p_payload->>'sourceBatchId') else 'W:'||wh end;
 else raise exception 'Unsupported movement';end if;
 if t in ('BATCH_TRANSFER','BATCH_STOCK','STAFF_ALLOWANCE','DAMAGE_CLEAR') and v_src is null then raise exception 'Missing source';end if;
 if v_src is not null then ctx:=public.bb_flow_context(v_src);end if;
 for x in select value from jsonb_array_elements(p_payload->'items') loop
 code:=case when t='DAMAGE_EXCHANGE_RECEIVE' then coalesce(nullif(x->>'replacementProductCode',''),x->>'productCode') else x->>'productCode' end;
 if doc is not null and not exists(select 1 from public.client_products cp where cp.client_id=p_payload->>'clientId' and cp.product_code=code and cp.active) then raise exception 'Product % does not belong to supplier',code;end if;
 if t in ('BATCH_TRANSFER','BATCH_STOCK','BACK_SALE') and p_payload->>'expiryPlanVersion'='1' and (nullif(code,'') is null or jsonb_typeof(x->'expiryParts') is distinct from 'array') then raise exception 'Missing expiry allocation';end if;
 if t='PURCHASE' and x ? 'expiryParts' then raise exception 'Use purchase line expiry';end if;total:=0;
 for part in select value from jsonb_array_elements(coalesce(x->'expiryParts',jsonb_build_array(x))) loop
 if coalesce(part->>'qty','') !~ '^[0-9]+([.][0-9]+)?$' or (part->>'qty')::numeric<=0 or (part->>'qty') is null then raise exception 'Invalid expiry quantity';end if;
 total:=total+(part->>'qty')::numeric;
 dt:=nullif(part->>'expiryDate','unknown')::date; if dt is not null and (not isfinite(dt) or dt::text<>part->>'expiryDate') then raise exception 'Invalid expiry';end if;
 if t in ('BATCH_TRANSFER','BATCH_STOCK','BACK_SALE') and p_payload->>'expiryPlanVersion'='1' and dt < greatest((now() at time zone 'Asia/Phnom_Penh')::date,nullif(p_payload->>'activityDate','')::date) then raise exception 'Expired stock for %',code;end if;
 if t not in ('BACK_SALE','RECEIVE_FROM_CLIENT','PURCHASE','DAMAGE_EXCHANGE_RECEIVE') and not (t='STOCK_DAMAGE' and p_payload->>'damageSource'='BATCH') then
 if not coalesce((ctx->'dates'->code) ? (part->>'expiryDate'),false) then raise exception 'Choose an existing source expiry for %',code;end if;
 elsif dt is null and not (t='BACK_SALE' and coalesce(p_payload->>'expiryPlanVersion','')='1' and coalesce(part->>'expiryDate','')='unknown' and coalesce(part->>'manual','false')<>'true') then raise exception 'Expiry required for %',code;end if;
 end loop;
 if total<=0 or total is distinct from (x->>'qty')::numeric then raise exception 'Expiry quantities must match %',code;end if;
 end loop;
 if t in ('BATCH_TRANSFER','BATCH_STOCK','BACK_SALE') and p_payload->>'expiryPlanVersion'='1' then
 live_lots:=public.bb_flow_plan_lots(v_src);
 with requested as (
 select i->>'productCode' c,case when t='BACK_SALE' and (p->>'manual')='true' then 'unknown' else p->>'expiryDate' end d,sum((p->>'qty')::numeric) q
 from jsonb_array_elements(p_payload->'items') i cross join lateral jsonb_array_elements(i->'expiryParts') p group by 1,2
 )
 select a.c into shortage from requested a where a.q>coalesce((select (j->>'qty')::numeric from jsonb_array_elements(live_lots->a.c->'lots') j where j->>'expiryDate'=a.d),0) limit 1;
 if shortage is not null then raise exception 'Expiry balance changed for %. Refresh stock and review quantities.',shortage;end if;
 end if;
 if manual then
 if exists(select from public.bb_batch_damage_reports where batch_id=p_payload->>'batchId' and reported_qty>received_qty) then raise exception 'Use Reported Damage to receive outstanding damage for this batch'; end if;
 if public.bb_has_location_access(wh) is not true then raise exception 'Warehouse access denied';end if;
 r:=public.bb_stock_save_batch_reference_internal(p_payload,'STOCK_DAMAGE');
 elsif t='BATCH_TRANSFER' then r:=public.bb_stock_transfer_between_open_batches(p_payload);
 else r:=public.bb_stock_save_movement(p_payload);end if;
 m:=nullif(r->>'movementId','');
 if m is null or coalesce((r->>'success')::boolean,false)=false then raise exception 'Stock save not confirmed: %',r->>'message';end if;
 if coalesce((r->>'duplicate')::boolean,false) then return r;end if;
 if t in ('BATCH_STOCK','BATCH_TRANSFER') then v_dst:='B:'||coalesce(nullif(r->>'targetBatchId',''),nullif(r->>'batchId',''),p_payload->>'targetBatchId');if v_dst is null then raise exception 'Missing target batch';end if;end if;
 for x in select value from jsonb_array_elements(p_payload->'items') loop
 code:=case when t='DAMAGE_EXCHANGE_RECEIVE' then coalesce(nullif(x->>'replacementProductCode',''),x->>'productCode') else x->>'productCode' end;
 for part in select value from jsonb_array_elements(coalesce(x->'expiryParts',jsonb_build_array(x))) loop
 n:=n+1;dt:=nullif(part->>'expiryDate','unknown')::date; if dt is not null and (not isfinite(dt) or dt::text<>part->>'expiryDate') then raise exception 'Invalid expiry';end if;
 if t='BACK_SALE' and p_payload->>'expiryPlanVersion'='1' and part->>'manual'='true' then
 insert into public.bb_flow_expiry values(rid,n,m,code,v_src,null,null,(part->>'qty')::numeric,auth.uid(),doc);
 n:=n+1;
 insert into public.bb_flow_expiry values(rid,n,m,code,null,v_dst,dt,(part->>'qty')::numeric,auth.uid(),doc);
 else
 insert into public.bb_flow_expiry values(rid,n,m,code,v_src,v_dst,dt,(part->>'qty')::numeric,auth.uid(),doc);
 end if;
 end loop;
 end loop;
 if v_src is not null and t not in ('BACK_SALE') and not manual and exists (
 select 1 from public.bb_flow_expiry a where a.request_id=rid and
 (select sum(case when b.dst=v_src then b.qty else 0 end-case when b.src=v_src then b.qty else 0 end) from public.bb_flow_expiry b where b.product_code=a.product_code and b.expiry_date is not distinct from a.expiry_date and (b.src=v_src or b.dst=v_src))<0
 ) then raise exception 'Insufficient stock for selected expiry'; end if;
 update public.stock_activity a set expiry_date=z.dt,inventory_controller_staff_id=public.bb_actor_staff_id(),inventory_controller_name_snapshot=(select staff_name from public.staff where staff_id=public.bb_actor_staff_id())
 from (select product_code,case when count(*)=1 then min(expiry_date) end dt from public.bb_flow_expiry where request_id=rid and (t<>'BACK_SALE' or dst is not null) group by product_code) z
 where a.movement_id=m and a.product_code=z.product_code and t<>'PURCHASE';
 if note_in is not null and t='STAFF_ALLOWANCE' and nullif(r->>'expenseId','') is not null then
 update public.expenses e set note=concat_ws(E'\n',nullif(e.note,''),note_in) where e.expense_id=r->>'expenseId' and strpos(coalesce(e.note,''),note_in)=0;
 end if;
 r:=r||jsonb_build_object('flowDocument',doc,'flowLines',p_payload->'items');
 update public.stock_movement_requests set response_payload=r where request_id=rid and movement_id=m;
 return r;
end $function$
