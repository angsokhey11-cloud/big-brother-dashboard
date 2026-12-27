-- Candidate only: reported batch damage and physical receipt are distinct custody steps.
begin;
create table bb_inventory_v2.held_damage_request (
 request_id text primary key, actor uuid not null, action text not null,
 payload jsonb not null, response jsonb not null
);
alter table bb_inventory_v2.held_damage_request enable row level security;
revoke all on bb_inventory_v2.held_damage_request from public,anon,authenticated;
create trigger held_damage_request_immutable before update or delete on bb_inventory_v2.held_damage_request
 for each row execute function bb_inventory_v2.protect_event();
create function bb_inventory_v2.damage_retry(p_id text,p_action text,p_payload jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare r bb_inventory_v2.held_damage_request%rowtype;
begin
 select * into r from bb_inventory_v2.held_damage_request where request_id=p_id;
 if not found then return null;end if;
 if r.actor is distinct from auth.uid() or r.action<>p_action or r.payload<>p_payload then
  raise exception 'Damage request reused with different identity or data';end if;
 return r.response||jsonb_build_object('duplicate',true);
end $$;

-- Normalize explicit expiry parts. Unknown is allowed only against an actual
-- unknown canonical lot. Dates on expired damaged goods are not forbidden.
create function bb_inventory_v2.damage_parts(p_item jsonb)
returns table(expiry_key date,qty numeric) language plpgsql stable security invoker set search_path='' as $$
declare x jsonb; q numeric; dt date; total numeric:=0;
begin
 if jsonb_typeof(p_item->'expiryParts') is distinct from 'array' or jsonb_array_length(p_item->'expiryParts')=0 then raise exception 'Explicit damage expiry allocation required';end if;
 for x in select value from jsonb_array_elements(p_item->'expiryParts') loop
  if coalesce(x->>'qty','') !~ '^[0-9]+([.][0-9]+)?$' or nullif(x->>'expiryDate','') is null then raise exception 'Invalid damage expiry part';end if;
  q:=(x->>'qty')::numeric;dt:=case when x->>'expiryDate'='unknown' then 'infinity'::date else (x->>'expiryDate')::date end;
  if q<=0 or q<>round(q,4) or (x->>'expiryDate'<>'unknown' and (not isfinite(dt) or dt::text<>x->>'expiryDate')) then raise exception 'Invalid damage expiry part';end if;
  total:=total+q; expiry_key:=dt;qty:=q;return next;
 end loop;
 if total is distinct from (p_item->>'qty')::numeric then raise exception 'Damage expiry quantity mismatch';end if;
end $$;

create function bb_inventory_v2.plan_damage_report(p_batch text,p_item jsonb,p_legacy_p numeric,p_legacy_z numeric)
returns numeric language plpgsql security invoker set search_path='' as $$
declare code text:=p_item->>'productCode';f record;live numeric;
begin
 select coalesce(sum(l.qty),0) into live from bb_inventory_v2.lot l where l.pool_key='GOOD' and l.scope_key='B:'||p_batch and l.product_code=code;
 if live is distinct from coalesce(p_legacy_p,0)+coalesce(p_legacy_z,0) or coalesce(p_legacy_p,0)<0 or coalesce(p_legacy_z,0)<0 then raise exception 'Damage batch quantity differs from canonical stock';end if;
 for f in select p.expiry_key,sum(p.qty) q from bb_inventory_v2.damage_parts(p_item) p group by p.expiry_key loop
  if f.q>coalesce((select l.qty from bb_inventory_v2.lot l where l.product_code=code and l.pool_key='GOOD' and l.scope_key='B:'||p_batch and l.expiry_key=f.expiry_key),0) then raise exception 'Insufficient damage stock for selected expiry';end if;
 end loop;
 return least(coalesce(p_legacy_p,0),(p_item->>'qty')::numeric);
end $$;

create function bb_inventory_v2.write_damage_report_parts(p_request text,p_move text,p_batch text,p_item jsonb,p_start integer)
returns integer language plpgsql security invoker set search_path='' as $$
declare f record; n integer:=p_start;
begin
 for f in select p.expiry_key,sum(p.qty) q from bb_inventory_v2.damage_parts(p_item) p group by p.expiry_key order by p.expiry_key loop
  n:=n+1;
  insert into public.bb_flow_expiry(request_id,line_no,movement_id,product_code,src,dst,expiry_date,qty,actor)
  values(p_request,n,p_move,p_item->>'productCode','B:'||p_batch,'D:HELD:'||p_batch,nullif(f.expiry_key,'infinity'::date),f.q,auth.uid());
 end loop;
 return n;
end $$;

-- Receipts consume pools attached to the specific reported damage movement,
-- matching the actual selected expiry and FIFO among matching reports.
-- Each report receipt and canonical transfer is written in one transaction.
create function bb_inventory_v2.receive_reported_parts(p_request text,p_move text,p_batch text,p_wh text,p_item jsonb,p_note text,p_controller text,p_day date,p_tx text,p_location text)
returns numeric language plpgsql security invoker set search_path='' as $$
declare code text:=p_item->>'productCode';k text:=jsonb_build_array('damage',p_move,code)::text;
 f record; l record; rem numeric; take numeric; n integer:=0; q numeric:=(p_item->>'qty')::numeric;
 reportrow public.bb_batch_damage_reports%rowtype;v_value numeric:=0;e_post bb_inventory_v2.event%rowtype;v_line integer;
begin
 insert into bb_inventory_v2.bridge_group values(k,p_move,'STOCK_DAMAGE',code,p_day,p_location,auth.uid(),q);
 insert into bb_inventory_v2.bridge_row values(p_tx,k,'BATCH_DAMAGE_HELD','DAMAGED',q);
 for f in select p.expiry_key,sum(p.qty) q from bb_inventory_v2.damage_parts(p_item) p group by p.expiry_key order by p.expiry_key loop
  rem:=f.q;
  for l in
   select r.report_id,z.pool_key,z.qty
   from public.bb_batch_damage_reports r
   join bb_inventory_v2.bridge_group g on g.movement_id=r.movement_id and g.product_code=r.product_code and g.kind='BATCH_DAMAGE_REPORT'
   join bb_inventory_v2.bridge_event be using(bridge_key)
   join bb_inventory_v2.event e on e.event_id=be.event_id and e.kind='DAMAGE'
   join bb_inventory_v2.lot z on z.product_code=e.product_code and z.pool_key=e.target_pool and z.scope_key='D:HELD:'||p_batch
   where r.batch_id=p_batch and r.product_code=code and r.reported_qty>r.received_qty and z.expiry_key=f.expiry_key and z.qty>0
   order by r.reported_at,r.report_id,z.pool_key
  loop
   exit when rem=0;
   select * into strict reportrow from public.bb_batch_damage_reports where report_id=l.report_id for update;
   take:=least(rem,l.qty,reportrow.reported_qty-reportrow.received_qty);
   if take<=0 then continue;end if;
   n:=n+1;
   e_post:=bb_inventory_v2.link_post(k,n,'TRANSFER',code,p_day,auth.uid(),take,'D:HELD:'||p_batch,'D:'||p_wh,nullif(f.expiry_key,'infinity'::date),nullif(f.expiry_key,'infinity'::date),null,null,l.pool_key);
   v_value:=v_value+e_post.value_usd;
   update public.bb_batch_damage_reports set received_qty=received_qty+take where report_id=l.report_id;
   -- Some reports use several cost pools for one date. Aggregate their physical
   -- receipt row below, rather than producing duplicate report/request keys.
   rem:=rem-take;
   insert into public.bb_batch_damage_receipts(request_id,report_id,qty,receiver_user_id,receiver_staff_id,movement_id,note)
   values(p_request,l.report_id,take,auth.uid(),p_controller,p_move,p_note)
   on conflict(request_id,report_id) do update set qty=public.bb_batch_damage_receipts.qty+excluded.qty;
  end loop;
  if rem<>0 then raise exception 'Received expiry does not match documented pending damage reports';end if;
  select coalesce(max(line_no),0)+1 into v_line from public.bb_flow_expiry where request_id=p_request;
  insert into public.bb_flow_expiry(request_id,line_no,movement_id,product_code,src,dst,expiry_date,qty,actor)
  values(p_request,v_line,p_move,code,'D:HELD:'||p_batch,'D:'||p_wh,nullif(f.expiry_key,'infinity'::date),f.q,auth.uid());
 end loop;
 return v_value;
end $$;
-- Read-only date plans for existing authorized batch-damage pending RPC.
create function bb_inventory_v2.damage_pending_payload(p_batch text,p_lines jsonb,p_report_access boolean)
returns jsonb language sql stable security invoker set search_path='' as $$
 with held as (
   select r.product_code,z.expiry_key,sum(z.qty) qty
   from public.bb_batch_damage_reports r
   join bb_inventory_v2.bridge_group g on g.movement_id=r.movement_id and g.product_code=r.product_code and g.kind='BATCH_DAMAGE_REPORT'
   join bb_inventory_v2.bridge_event be using(bridge_key)
   join bb_inventory_v2.event e on e.event_id=be.event_id and e.kind='DAMAGE'
   join bb_inventory_v2.lot z on z.product_code=e.product_code and z.pool_key=e.target_pool and z.scope_key='D:HELD:'||p_batch
   where r.batch_id=p_batch and r.reported_qty>r.received_qty and z.qty>0 group by 1,2
 ), per_product as (
   select product_code,jsonb_agg(jsonb_build_object('expiryDate',coalesce(nullif(expiry_key,'infinity'::date)::text,'unknown'),'qty',qty) order by expiry_key) lots
   from held group by product_code
 ), good_parts as (
   select product_code,jsonb_agg(jsonb_build_object('expiryDate',coalesce(nullif(expiry_key,'infinity'::date)::text,'unknown'),'qty',qty) order by expiry_key) lots
   from bb_inventory_v2.lot where p_report_access and pool_key='GOOD' and scope_key='B:'||p_batch and qty>0 group by product_code
 )
 select jsonb_build_object('items',coalesce((select jsonb_agg(x.value||jsonb_build_object('expiryLots',coalesce(p.lots,'[]'::jsonb)) order by x.ordinality)
  from jsonb_array_elements(p_lines) with ordinality x(value,ordinality) left join per_product p on p.product_code=x.value->>'productCode'),'[]'::jsonb),
  'goodExpiryLots',coalesce((select jsonb_object_agg(product_code,lots) from good_parts),'{}'::jsonb),'inventoryCostVersion',2)
$$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
