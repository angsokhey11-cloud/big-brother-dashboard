-- Candidate only: approved physical warehouse count gain/loss, noncash.
begin;
alter table bb_inventory_v2.event drop constraint event_kind_check;
alter table bb_inventory_v2.event add constraint event_kind_check check(kind in
 ('PURCHASE_RECEIPT','FREE_RECEIPT','SALE','SALE_REVERSAL','TRANSFER','EXPIRY_ADJUST','DAMAGE','DAMAGE_WRITE_OFF','DAMAGE_RECOVER','STAFF_ALLOWANCE','SUPPLIER_RETURN','SWAP_OUT','SWAP_IN','DAMAGE_CLAIM_OUT','CLAIM_RECEIPT','BORROW_RECEIPT','BORROW_RETURN','COUNT_GAIN','COUNT_LOSS'));
do $patch$
declare d text:=pg_get_functiondef('bb_inventory_v2.post(text,text,text,date,text,text,numeric,text,text,date,date,numeric,text,text)'::regprocedure); n text;
begin
 if md5(d)<>'9fb43b1609e85b6c433585abaee16cf4' then raise exception 'Count posting source drift';end if;
 n:=replace(d,'''CLAIM_RECEIPT'',''BORROW_RECEIPT'')','''CLAIM_RECEIPT'',''BORROW_RECEIPT'',''COUNT_GAIN'')');
 n:=replace(n,'''BORROW_RECEIPT'' then','''BORROW_RECEIPT'',''COUNT_GAIN'' then');
 n:=replace(n,'''STAFF_ALLOWANCE'',''SWAP_OUT'',''BORROW_RETURN'' then','''STAFF_ALLOWANCE'',''SWAP_OUT'',''BORROW_RETURN'',''COUNT_LOSS'' then');
 if n=d or strpos(n,'''BORROW_RECEIPT'',''COUNT_GAIN'' then')=0 or strpos(n,'''BORROW_RETURN'',''COUNT_LOSS'' then')=0 or strpos(n,'''BORROW_RECEIPT'',''COUNT_GAIN'') and p_value')=0 then raise exception 'Count posting anchors missing';end if;
 execute n;
end $patch$;

create function bb_inventory_v2.adjust_count(p jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare actor uuid:=auth.uid(); rid text:=nullif(btrim(p->>'requestId'),''); code text:=nullif(btrim(p->>'productCode'),'');
 loc text:=public.bb_stock_default_warehouse_internal(); scope text:=p->>'scope'; day date:=(now() at time zone 'Asia/Phnom_Penh')::date;
 day_exp date; expected numeric; counted numeric; before_qty numeric; delta numeric; q numeric;
 why text:=nullif(btrim(p->>'reason'),''); evidence text:=nullif(btrim(p->>'costEvidence'),'');
 explicit_cost numeric; val numeric; bp_qty numeric;bp_value numeric; after_qty numeric;after_value numeric;
 old_req public.stock_movement_requests%rowtype; prod public.products%rowtype; e bb_inventory_v2.event%rowtype;
 loc_name text; staff text; staff_name text; compat jsonb; movement text; k text; trx text; bucket text;
 rem numeric; paid numeric; free numeric; piece numeric; booked numeric; piece_value numeric; n integer:=0;
 response jsonb; aid bigint; rev text;
begin
 if actor is null or public.bb_is_active_user() is not true or public.bb_is_admin() is not true or public.bb_stock_keyin_route_access('create') is not true then raise exception 'Admin count adjustment access required';end if;
 if (select enabled from bb_inventory_v2.control where singleton) is not true then raise exception 'Count adjustment requires Inventory V2';end if;
 if scope is distinct from 'W:'||loc or public.bb_has_location_access(loc) is not true then raise exception 'Count adjustment requires authorized default warehouse';end if;
 select location_name into strict loc_name from public.locations where location_code=loc and active;
 staff:=public.bb_actor_staff_id();select s.staff_name into strict staff_name from public.staff s where s.staff_id=staff;
 if rid is null or length(rid)>160 or code is null or why is null or length(why)>500 or coalesce(p->>'expiryDate','')='' then raise exception 'Product, expiry, request and count reason required';end if;
 if coalesce(p->>'expectedQty','') !~ '^[0-9]+([.][0-9]+)?$' or coalesce(p->>'countedQty','') !~ '^[0-9]+([.][0-9]+)?$' then raise exception 'Valid recorded and counted quantities required';end if;
 expected:=(p->>'expectedQty')::numeric; counted:=(p->>'countedQty')::numeric;
 if expected<>round(expected,4) or counted<>round(counted,4) or greatest(expected,counted)>=1e10 then raise exception 'Invalid count precision or quantity';end if;
 day_exp:=nullif(p->>'expiryDate','unknown')::date;
 if day_exp is not null and (not isfinite(day_exp) or day_exp::text<>p->>'expiryDate') then raise exception 'Invalid recorded expiry';end if;
 perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||code,0));
 select * into old_req from public.stock_movement_requests where request_id=rid;
 if found then
  if old_req.created_by is distinct from actor or old_req.response_payload->>'countFingerprint' is distinct from md5(p::text) then raise exception 'Count adjustment request reused';end if;
  return old_req.response_payload||jsonb_build_object('duplicate',true);
 end if;
 select * into strict prod from public.products where product_code=code and coalesce(active,true) and coalesce(track_stock,true) and upper(coalesce(item_type,'PRODUCT'))='PRODUCT';
 compat:=bb_inventory_v2.scope_plan(scope)->code;
 paid:=coalesce((compat->>'purchased')::numeric,0);free:=coalesce((compat->>'zero')::numeric,0);
 select coalesce(sum(qty),0) into before_qty from bb_inventory_v2.lot where product_code=code and pool_key='GOOD' and scope_key=scope and expiry_key=coalesce(day_exp,'infinity'::date);
 if before_qty<>expected then raise exception 'Recorded quantity changed; refresh stock';end if;
 delta:=counted-before_qty;q:=abs(delta);
 if delta=0 then raise exception 'No count difference';end if;
 select qty,value_usd into bp_qty,bp_value from bb_inventory_v2.pool where product_code=code and pool_key='GOOD' for update;
 bp_qty:=coalesce(bp_qty,0);bp_value:=coalesce(bp_value,0);
 if delta>0 then
  if day_exp is null then raise exception 'Actual expiry required for excess stock';end if;
  if bp_qty>0 then
   if p?'approvedUnitCost' or p?'costEvidence' then raise exception 'Existing moving average must be used';end if;
   val:=round(bp_value*q/bp_qty,6);
  else
   if coalesce(p->>'approvedUnitCost','') !~ '^[0-9]+([.][0-9]+)?$' or evidence is null or length(evidence)>500 then raise exception 'Approved USD unit cost and evidence required without an existing cost pool';end if;
   explicit_cost:=(p->>'approvedUnitCost')::numeric;
   if explicit_cost<>round(explicit_cost,6) or explicit_cost>=1e8 then raise exception 'Invalid approved unit cost';end if;
   val:=round(explicit_cost*q,6);
  end if;
 elsif p?'approvedUnitCost' or p?'costEvidence' then raise exception 'Missing stock must use current carrying value';end if;
 movement:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'movement_id','STK',6);
 k:=jsonb_build_array('count',movement,code)::text;
 insert into bb_inventory_v2.bridge_group values(k,movement,'INVENTORY_COUNT',code,day,loc,actor,q);
 if delta>0 then
  e:=bb_inventory_v2.link_post(k,1,'COUNT_GAIN',code,day,actor,q,null,scope,null,day_exp,val);
 else
  e:=bb_inventory_v2.link_post(k,1,'COUNT_LOSS',code,day,actor,q,scope,null,day_exp,null);
 end if;
 rem:=q;booked:=round(e.value_usd,2);
 while rem>0 loop
  n:=n+1;
  if delta>0 then piece:=rem;bucket:='WAREHOUSE_GOOD';
  elsif free>0 then piece:=least(free,rem);free:=free-piece;bucket:='WAREHOUSE_ZERO_COST';
  else piece:=rem;paid:=paid-piece;bucket:='WAREHOUSE_GOOD';if paid<0 then raise exception 'Insufficient technical compatibility quantity';end if;end if;
  piece_value:=case when piece=rem then booked else round(booked*piece/rem,2) end;
  booked:=booked-piece_value;rem:=rem-piece;
  trx:=public.bb_next_prefixed_id('public.stock_activity'::regclass,'transaction_id','TRX',6);
  insert into public.stock_activity(transaction_id,activity_date,activity_type,product_code,product_name_snapshot,qty,unit_snapshot,
   location_code,from_location_code,to_location_code,location_name_snapshot,inventory_controller_staff_id,inventory_controller_name_snapshot,reference_no,note,source_created_at,
   movement_id,flow,movement_type,from_bucket,to_bucket,source_entity_type,source_id,source_name,unit_cost,line_value,expiry_date,client_request_id)
  values(trx,day,case when delta>0 then 'Inventory Count Gain' else 'Inventory Count Loss' end,code,prod.product_name,piece,coalesce(prod.unit,''),
   loc,case when delta<0 then loc end,case when delta>0 then loc end,loc_name,staff,staff_name,rid,why,now(),movement,
   case when delta>0 then 'INFLOW' else 'OUTFLOW' end,'INVENTORY_COUNT',case when delta>0 then 'ADJUSTMENT_COUNT' else bucket end,
   case when delta>0 then bucket else 'ADJUSTMENT_COUNT' end,'INVENTORY_COUNT',rid,'Inventory Count Adjustment',round(e.value_usd/q,4),
   case when delta>0 then piece_value else -piece_value end,day_exp,rid);
  insert into bb_inventory_v2.bridge_row values(trx,k,case when delta>0 then 'ADJUSTMENT_COUNT' else bucket end,case when delta>0 then bucket else 'ADJUSTMENT_COUNT' end,piece);
 end loop;
 insert into public.bb_flow_expiry(request_id,line_no,movement_id,product_code,src,dst,expiry_date,qty,actor,document_no)
 values(rid,1,movement,code,case when delta<0 then scope end,case when delta>0 then scope end,day_exp,q,actor,rid);
 perform bb_inventory_v2.scope_plan(scope);
 select qty,value_usd into strict after_qty,after_value from bb_inventory_v2.pool where product_code=code and pool_key='GOOD';
 if after_qty<>bp_qty+delta or after_value<>bp_value+(case when delta>0 then e.value_usd else -e.value_usd end) or e.cogs_usd<>0 or e.expense_usd<>0 then raise exception 'Count adjustment accounting conservation failed';end if;
 insert into public.bb_audit_log(actor_user_id,actor_staff_id,module,action,record_type,record_id,reference_no,reason,before_state,after_state,metadata)
 values(actor,staff,'Stock Management','INVENTORY_COUNT_ADJUSTMENT','inventory_count',code,rid,why,
 jsonb_build_object('scope',scope,'expiry',coalesce(day_exp::text,'unknown'),'qty',before_qty,'poolQty',bp_qty,'poolValue',bp_value),
 jsonb_build_object('scope',scope,'expiry',coalesce(day_exp::text,'unknown'),'qty',counted,'poolQty',after_qty,'poolValue',after_value),
 jsonb_build_object('eventId',e.event_id,'movementId',movement,'approvedUnitCost',explicit_cost,'costEvidence',evidence,'valueDeltaUSD',after_value-bp_value)) returning audit_id into aid;
 rev:=public.bb_stock_touch_revision_internal();
 response:=jsonb_build_object('success',true,'inventoryCostVersion',2,'requestId',rid,'movementId',movement,'eventId',e.event_id,'auditId',aid,
 'countFingerprint',md5(p::text),'revision',rev,'recordedQty',before_qty,'countedQty',counted,'quantityDelta',delta,'valueDeltaUSD',after_value-bp_value);
 insert into public.stock_movement_requests(request_id,movement_id,response_payload,created_by) values(rid,movement,response,actor);
 return response;
end $$;

create function bb_inventory_v2.inventory_adjustment_report(p_start date,p_end date)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare result jsonb;
begin
 if not bb_inventory_v2.is_v2_period(p_start,p_end) then raise exception 'V2 adjustment period required';end if;
 if exists(select from bb_inventory_v2.event e left join bb_inventory_v2.bridge_event b using(event_id) left join bb_inventory_v2.bridge_group g using(bridge_key)
  where e.kind in ('COUNT_GAIN','COUNT_LOSS') and e.business_date>=p_start and e.business_date<p_end
  and (g.kind is distinct from 'INVENTORY_COUNT' or g.business_date is distinct from e.business_date or g.product_code is distinct from e.product_code or g.qty is distinct from e.qty))
 then raise exception 'Unlinked inventory count adjustment';end if;
 with t as (select coalesce(sum(value_usd) filter(where kind='COUNT_GAIN'),0) gain,coalesce(sum(value_usd) filter(where kind='COUNT_LOSS'),0) loss,count(*) entries
 from bb_inventory_v2.event where kind in ('COUNT_GAIN','COUNT_LOSS') and business_date>=p_start and business_date<p_end)
 select jsonb_build_object('gainUSD',round(gain,2),'lossUSD',round(loss,2),'netUSD',round(gain-loss,2),'gainExactUSD',gain,'lossExactUSD',loss,
 'displayRoundingUSD',round(gain-loss,2)-round(gain,2)+round(loss,2),'count',entries,'treatment','NONCASH_INVENTORY_ADJUSTMENT_OUTSIDE_SALE_COGS') into result from t;
 return result;
end $$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_save_adjustment(jsonb)'::regprocedure); n text;
begin
 if md5(d)<>'8eaf12fc3a9f9a462bfd5290a03e50c8' then raise exception 'Count adjustment RPC source drift';end if;
 n:=replace(d,'  if p_payload->>''adjustmentType''=''EXPIRY'' then',E'  if p_payload->>''adjustmentType''=''COUNT'' then\n    return bb_inventory_v2.adjust_count(p_payload);\n  end if;\n  if p_payload->>''adjustmentType''=''EXPIRY'' then');
 if n=d then raise exception 'Count adjustment RPC anchor missing';end if;execute n;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_report_income_statement(integer,integer)'::regprocedure); n text;
begin
 if md5(d)<>'e46320bd0c4314dc0c3ab2f4b5a4bb91' then raise exception 'Income Statement source drift';end if;
 n:=replace(d,'v_stock jsonb;','v_adjustment jsonb; v_adjustment_net numeric:=0; v_stock jsonb;');
 n:=replace(n,'    v_stock:=bb_inventory_v2.stock_settlement_report(v_start,v_end);',E'    v_adjustment:=bb_inventory_v2.inventory_adjustment_report(v_start,v_end);\n    v_adjustment_net:=(v_adjustment->>''netUSD'')::numeric;\n    v_stock:=bb_inventory_v2.stock_settlement_report(v_start,v_end);');
 n:=replace(n,'v_after_opex+v_stock_net-v_purchase_variance_net','v_after_opex+v_stock_net-v_purchase_variance_net+v_adjustment_net');
 n:=replace(n,'''purchaseCostVarianceSection'',v_purchase_variance);','''purchaseCostVarianceSection'',v_purchase_variance,''inventoryAdjustmentSection'',v_adjustment);');
 n:=replace(n,'''stockSettlementGainUSD'',v_stock->''gainUSD''','''inventoryAdjustmentNetUSD'',v_adjustment_net,''stockSettlementGainUSD'',v_stock->''gainUSD''');
 if n=d or strpos(n,'v_adjustment_net-v_nonop')=0 or strpos(n,'''inventoryAdjustmentSection'',v_adjustment')=0 then raise exception 'Income Statement adjustment anchors missing';end if;
 execute n;
end $patch$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
