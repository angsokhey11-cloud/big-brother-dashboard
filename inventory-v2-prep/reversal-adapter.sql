-- Isolated V2 return planner. Financial/stock RPC still authorizes the
-- invoice and writes sales_returns, stock rows and audit in one transaction.
begin;
create function bb_inventory_v2.remaining_return_parts(p_line text)
returns table(product_code text,stock_source text,source_created_at timestamptz,transaction_id text,available_qty numeric)
language sql stable security invoker set search_path='' as $$
 with original as (
  select a.* from public.invoice_lines il
  join public.sales_stock_sync sy on sy.invoice_id=il.invoice_id
  join public.stock_activity a on a.movement_id=sy.stock_movement_id
  where il.line_id=p_line and split_part(a.client_request_id,':',2)=il.line_id
  and a.movement_type in ('DIRECT_SALE','BATCH_SALE') and a.to_bucket='EXTERNAL'
  and a.from_bucket in ('WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST','BATCH_PENDING','BATCH_ZERO_COST')
 ), bases as (
  select a.transaction_id,e.event_id original_id,e.qty base_qty
  from original a join bb_inventory_v2.bridge_row br using(transaction_id)
  join bb_inventory_v2.bridge_event be using(bridge_key) join bb_inventory_v2.event e using(event_id)
  where e.kind='SALE' and e.product_code=a.product_code
  union all
  select a.transaction_id,l.original_sale_id,l.remaining_qty
  from original a join bb_inventory_v2.legacy_sale_basis l on l.original_sale_id='legacy:'||a.transaction_id and l.product_code=a.product_code
  where a.activity_date<(select cutover from bb_inventory_v2.control where singleton)
  and not exists(select from bb_inventory_v2.bridge_row br where br.transaction_id=a.transaction_id)
 ), rem as (
  select b.transaction_id,sum(b.base_qty-coalesce((select sum(z.qty) from bb_inventory_v2.event z where z.original_sale_id=b.original_id),0)) available
  from bases b group by b.transaction_id
 )
 select a.product_code,case when a.from_bucket in ('WAREHOUSE_ZERO_COST','BATCH_ZERO_COST') then 'ZERO_COST' else 'PURCHASED' end,
 a.source_created_at,a.transaction_id,r.available
 from original a join rem r using(transaction_id) where r.available>0
$$;

-- The return quantity is the only financial input. For a partial group
-- return with multiple SKU candidates, require the actually returned SKU(s).
-- Never let the client choose the historical costing bucket.
create function bb_inventory_v2.return_plan(p_line public.invoice_lines,p_qty numeric,p_products jsonb default null)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare x record; f record; remaining numeric; sold_remaining numeric;
 cnt integer; target jsonb; q numeric; rem numeric; take numeric; accum jsonb:='[]'; code text;
begin
 if p_qty is null or p_qty<=0 or p_qty<>round(p_qty,4) then raise exception 'Invalid reversal quantity precision';end if;
 select p_line.qty-coalesce(sum(sr.qty),0) into sold_remaining from public.sales_returns sr where sr.line_id=p_line.line_id;
 select coalesce(sum(b.available_qty),0),count(distinct b.product_code) into remaining,cnt from bb_inventory_v2.remaining_return_parts(p_line.line_id) b;
 if remaining is distinct from sold_remaining or p_qty>remaining then raise exception 'Original sale quantities or approved COGS are unavailable; reconciliation required';end if;
 if upper(coalesce(p_line.entry_type,'EXACT'))='EXACT' then
  if cnt<>1 or not exists(select from bb_inventory_v2.remaining_return_parts(p_line.line_id) b where b.product_code=p_line.product_code) then raise exception 'Original exact product mismatch';end if;
  target:=jsonb_build_array(jsonb_build_object('productCode',p_line.product_code,'qty',p_qty));
 elsif cnt=1 then
  select b.product_code into code from bb_inventory_v2.remaining_return_parts(p_line.line_id) b limit 1;
  target:=jsonb_build_array(jsonb_build_object('productCode',code,'qty',p_qty));
 elsif p_qty=remaining and (p_products is null or p_products='[]'::jsonb) then
  select jsonb_agg(jsonb_build_object('productCode',b.product_code,'qty',b.qty) order by b.product_code) into target
  from (select product_code,sum(available_qty) qty from bb_inventory_v2.remaining_return_parts(p_line.line_id) group by 1) b;
 else
  if jsonb_typeof(p_products) is distinct from 'array' or jsonb_array_length(p_products)=0 then raise exception 'Select actual returned products for a partial Group reversal';end if;
  target:=p_products;
 end if;
 if exists (select from jsonb_array_elements(target) j where nullif(j->>'productCode','') is null or coalesce(j->>'qty','') !~ '^[0-9]+([.][0-9]+)?$' or (j->>'qty')::numeric<=0 or (j->>'qty')::numeric<>round((j->>'qty')::numeric,4))
 or (select coalesce(sum((j->>'qty')::numeric),0) from jsonb_array_elements(target) j)<>p_qty then raise exception 'Returned product quantities must equal reversal quantity';end if;
 for x in select j->>'productCode' code,sum((j->>'qty')::numeric) qty from jsonb_array_elements(target) j group by 1 order by 1 loop
  rem:=x.qty;
  -- FIFO across immutable issue rows; each source only restores its own
  -- original COGS through the bridge (including the technical free bucket).
  for f in select * from bb_inventory_v2.remaining_return_parts(p_line.line_id) b where b.product_code=x.code order by b.source_created_at nulls last,b.transaction_id loop
   exit when rem=0;take:=least(rem,f.available_qty);
   accum:=accum||jsonb_build_array(jsonb_build_object('productCode',x.code,'source',f.stock_source,'qty',take));rem:=rem-take;
  end loop;
  if rem<>0 then raise exception 'Returned product % exceeds original remaining quantity',x.code;end if;
 end loop;
 select jsonb_agg(jsonb_build_object('productCode',a.code,'source',a.src,'qty',a.qty) order by a.code,a.src) into accum
 from (select j->>'productCode' code,j->>'source' src,sum((j->>'qty')::numeric) qty from jsonb_array_elements(accum) j group by 1,2) a;
 return accum;
end $$;

create function bb_inventory_v2.return_detail(p_line text,p_financial_remaining numeric)
returns jsonb language sql stable security invoker set search_path='' as $$
 select jsonb_build_object('inventoryCostVersion',2,'requiresSourceSelection',false,
 'returnBasisReady',coalesce(sum(x.qty),0)=p_financial_remaining,
 'returnProducts',coalesce(jsonb_agg(jsonb_build_object('productCode',x.code,'productName',coalesce(p.product_name,x.code),'qty',x.qty) order by x.code),'[]'::jsonb))
 from (select b.product_code code,sum(b.available_qty) qty from bb_inventory_v2.remaining_return_parts(p_line) b group by 1) x
 left join public.products p on p.product_code=x.code
$$;
revoke execute on function bb_inventory_v2.remaining_return_parts(text), bb_inventory_v2.return_plan(public.invoice_lines,numeric,jsonb),bb_inventory_v2.return_detail(text,numeric) from public,anon,authenticated;
commit;
