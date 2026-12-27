-- Candidate only. Canonical adjustments are translated to legacy counters
-- inside the original authorized, serialized Batch Editor transaction.
begin;
create table bb_inventory_v2.batch_edit_request(
 request_id text primary key, actor uuid not null, fingerprint text not null, movement_id text not null
);
create function bb_inventory_v2.batch_edit_items(p_payload jsonb,p_batch text,p_warehouse text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
 b_plan jsonb:=bb_inventory_v2.scope_plan('B:'||p_batch);
 w_plan jsonb:=bb_inventory_v2.scope_plan('W:'||p_warehouse);
 output jsonb:='{}'; row_data record; item jsonb; part jsonb; code text; q numeric; delta numeric;
 old_p numeric;old_z numeric;split_p numeric;split_z numeric;source_plan jsonb;
 seen text[]:='{}'; dates text[]; expiry text; part_qty numeric; total numeric; available numeric;
 business_day date:=(now() at time zone 'Asia/Phnom_Penh')::date;
begin
 if p_payload->>'inventoryCostVersion' is distinct from '2' or jsonb_typeof(p_payload->'adjustments') is distinct from 'array'
   or jsonb_array_length(p_payload->'adjustments')=0 then raise exception 'Unified batch correction requires quantity and expiry adjustments';end if;
 for row_data in select product_code,purchased_issued_qty,zero_cost_issued_qty from public.stock_batch_items where batch_id=p_batch loop
  output:=jsonb_set(output,array[row_data.product_code],jsonb_build_object('productCode',row_data.product_code,
    'purchasedQty',coalesce(row_data.purchased_issued_qty,0),'zeroCostQty',coalesce(row_data.zero_cost_issued_qty,0)),true);
 end loop;
 for item in select value from jsonb_array_elements(p_payload->'adjustments') loop
  code:=nullif(btrim(item->>'productCode'),'');delta:=(item->>'deltaQty')::numeric;
  if code is null or code=any(seen) or delta is null or not (abs(delta)>0) or delta<>round(delta,4)
   or jsonb_typeof(item->'expiryParts') is distinct from 'array' or jsonb_array_length(item->'expiryParts')=0 then raise exception 'Invalid batch adjustment quantity or expiry plan';end if;
  seen:=array_append(seen,code);q:=abs(delta);
  source_plan:=case when delta>0 then w_plan->code else b_plan->code end;
  if source_plan is null or q>(source_plan->>'quantity')::numeric then raise exception 'Insufficient source balance for %',code;end if;
  total:=0;dates:='{}';
  for part in select value from jsonb_array_elements(item->'expiryParts') loop
   expiry:=nullif(part->>'expiryDate','');part_qty:=(part->>'qty')::numeric;
   if expiry is null or expiry=any(dates) or part_qty is null or part_qty<=0 or part_qty<>round(part_qty,4)
     then raise exception 'Invalid batch expiry quantities for %',code;end if;
   if expiry<>'unknown' then
    if expiry !~ '^\d{4}-\d{2}-\d{2}$' or to_char(expiry::date,'YYYY-MM-DD')<>expiry then raise exception 'Invalid expiry date';end if;
    if delta>0 and expiry::date<business_day then raise exception 'Expired stock cannot be issued to batch';end if;
   end if;
   select coalesce(sum((x->>'qty')::numeric),0) into available from jsonb_array_elements(source_plan->'lots') x where x->>'expiryDate'=expiry;
   if part_qty>available then raise exception 'Insufficient expiry balance for %',code;end if;
   total:=total+part_qty; dates:=array_append(dates,expiry);
  end loop;
  if total<>q then raise exception 'Batch correction expiry quantity mismatch for %',code;end if;
  old_p:=coalesce((output->code->>'purchasedQty')::numeric,0);old_z:=coalesce((output->code->>'zeroCostQty')::numeric,0);
  split_z:=least(q,(source_plan->>'zero')::numeric);split_p:=q-split_z;
  if split_p>(source_plan->>'purchased')::numeric or split_z is null or split_p is null then raise exception 'Technical compatibility balance mismatch';end if;
  if delta<0 then split_p:=-split_p;split_z:=-split_z;end if;
  if old_p+split_p<0 or old_z+split_z<0 then raise exception 'Batch correction exceeds issued quantity';end if;
  output:=jsonb_set(output,array[code],jsonb_build_object('productCode',code,'purchasedQty',old_p+split_p,'zeroCostQty',old_z+split_z),true);
 end loop;
 return (select coalesce(jsonb_agg(value order by key),'[]'::jsonb) from jsonb_each(output));
end $$;
create function bb_inventory_v2.record_batch_edit(p_payload jsonb,p_batch text,p_warehouse text,p_request text,p_movement text)
returns void language plpgsql security invoker set search_path='' as $$
declare item jsonb; part jsonb; code text; delta numeric; src text; dst text; n integer:=0;
begin
 for item in select value from jsonb_array_elements(p_payload->'adjustments') loop
  code:=item->>'productCode';delta:=(item->>'deltaQty')::numeric;
  src:=case when delta>0 then 'W:'||p_warehouse else 'B:'||p_batch end;
  dst:=case when delta>0 then 'B:'||p_batch else 'W:'||p_warehouse end;
  for part in select value from jsonb_array_elements(item->'expiryParts') loop
   n:=n+1;
   insert into public.bb_flow_expiry(request_id,line_no,movement_id,product_code,src,dst,expiry_date,qty,actor,document_no)
   values(p_request,n,p_movement,code,src,dst,nullif(part->>'expiryDate','unknown')::date,(part->>'qty')::numeric,auth.uid(),p_batch);
  end loop;
 end loop;
 insert into bb_inventory_v2.batch_edit_request values(p_request,auth.uid(),md5(p_payload::text),p_movement);
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
revoke all on bb_inventory_v2.batch_edit_request from public,anon,authenticated;
commit;
