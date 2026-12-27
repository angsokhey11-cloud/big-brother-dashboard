-- Candidate only. Check the approved pre-cutover reversal basis against
-- recorded issue and return amounts. No recalculation from rounded unit cost.
begin;
create function bb_inventory_v2.verify_legacy_opening() returns void
language plpgsql security invoker set search_path='' as $$
declare problem text;
begin
 if not exists(select from bb_inventory_v2.control where singleton and not enabled and snapshot_ref is not null)
 or exists(select from bb_inventory_v2.event) then raise exception 'Requires inactive opening snapshot';end if;
 with issued as (
  select sy.invoice_id,i.line_id,a.transaction_id,a.product_code,a.qty,a.line_value,
   a.from_bucket in ('BATCH_ZERO_COST','WAREHOUSE_ZERO_COST') free_source,i.qty invoice_qty,
   b.remaining_qty,b.remaining_value_usd,b.product_code basis_product
  from public.stock_activity a
  left join public.sales_stock_sync sy on sy.stock_movement_id=a.movement_id
  left join public.invoice_lines i on i.invoice_id=sy.invoice_id and i.line_id=split_part(a.client_request_id,':',2)
  left join bb_inventory_v2.legacy_sale_basis b on b.original_sale_id='legacy:'||a.transaction_id
  where a.movement_type in ('BATCH_SALE','DIRECT_SALE') and a.to_bucket='EXTERNAL'
  and a.from_bucket in ('BATCH_PENDING','BATCH_ZERO_COST','WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST')
 ), buckets as (
  select invoice_id,line_id,product_code,free_source,sum(qty) qty,sum(line_value) amount,
   count(*) parts, bool_or(line_value is null or line_value<0 or qty is null or qty<=0 or basis_product<>product_code) invalid,
   sum(coalesce(remaining_qty,0)) seeded_qty,sum(coalesce(remaining_value_usd,0)) seeded_value
  from issued group by 1,2,3,4
 ), returns as (
  select sr.invoice_id,sr.line_id,a.product_code,a.to_bucket in ('BATCH_ZERO_COST','WAREHOUSE_ZERO_COST') free_source,
   sum(a.qty) qty,sum(a.line_value) amount,bool_or(a.line_value is null or a.line_value<0 or a.qty is null or a.qty<=0) invalid
  from public.stock_activity a left join public.sales_returns sr on sr.return_id=a.reference_no
  where a.movement_type in ('DIRECT_SALE_RETURN','BATCH_SALE_RETURN','POSTCLOSE_SALE_RETURN')
  group by 1,2,3,4
 ), financial as (
  select invoice_id,line_id,sum(qty) qty from public.sales_returns group by 1,2
 ), exceptions as (
  select 'source, quantity or booked amount' reason
  from buckets b full join returns r using(invoice_id,line_id,product_code,free_source)
  where b.line_id is null or b.parts<>1 or b.invalid or r.invalid
   or b.qty-coalesce(r.qty,0) is distinct from b.seeded_qty
   or b.amount-coalesce(r.amount,0) is distinct from b.seeded_value
  union all
  select 'invoice outstanding quantity' from issued i left join financial f using(invoice_id,line_id)
  group by i.invoice_id,i.line_id,i.invoice_qty,f.qty
  having sum(i.qty) is distinct from i.invoice_qty
   or sum(coalesce(i.remaining_qty,0)) is distinct from i.invoice_qty-coalesce(f.qty,0)
  union all
  select 'unmatched historical basis' from bb_inventory_v2.legacy_sale_basis b
  where not exists(select from issued i where b.original_sale_id='legacy:'||i.transaction_id)
 )
 select reason into problem from exceptions limit 1;
 if problem is not null then raise exception 'Legacy opening mismatch: %',problem;end if;
end $$;
revoke execute on function bb_inventory_v2.verify_legacy_opening() from public,anon,authenticated;
do $patch$
declare d text:=pg_get_functiondef('bb_inventory_v2.seed_approved_opening(date,text,jsonb,jsonb,jsonb,jsonb,jsonb,jsonb,text)'::regprocedure);
 anchor text:=' perform bb_inventory_v2.assert_balanced();';
begin
 if md5(d)<>'c5c29c67fc5c81eb1bccc7b2065fefba' or strpos(d,anchor)=0 then raise exception 'Opening loader changed';end if;
 execute replace(d,anchor,' perform bb_inventory_v2.verify_legacy_opening();'||chr(10)||anchor);
end $patch$;
commit;
