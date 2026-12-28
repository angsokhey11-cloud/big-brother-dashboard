-- Private reconciliation calculation. No write to live inventory tables.
-- This is a deliberately restricted first projection: only GOOD pools and the
-- non-obligation event classes below. Unsupported dependencies block, never
-- silently fall back to old values. Use in approved isolated rehearsal only.
create function bb_accounting_period.project_good(
 p_cutover date,p_open_pools jsonb,p_open_lots jsonb,p_legacy_basis jsonb,
 p_legacy_changes jsonb,p_events jsonb
) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare
 pools jsonb:='{}'; lots jsonb:='{}'; basis jsonb:='{}'; seen jsonb:='{}'; costs jsonb:='{}'; opening jsonb; opening_lots jsonb;
 x record; a record; k text; sk text; tk text; lq numeric; q numeric; v numeric; val numeric;
 oq numeric; ov numeric; prevq numeric; prevv numeric; newq numeric; newv numeric; qsum numeric;
 prior_stamp timestamptz; prior_product text; month_cogs jsonb:='{}'; month_key text;
begin
 if p_cutover is null or not isfinite(p_cutover) or extract(day from p_cutover)<>1
 or jsonb_typeof(p_open_pools) is distinct from 'array'
 or jsonb_typeof(p_open_lots) is distinct from 'array'
 or jsonb_typeof(p_legacy_basis) is distinct from 'array'
 or jsonb_typeof(p_legacy_changes) is distinct from 'array'
 or jsonb_typeof(p_events) is distinct from 'array' then raise exception 'Invalid replay input';end if;
 -- Decimal JSON values remain numeric, with exact six-place carrying values.
 for x in select * from jsonb_to_recordset(p_open_pools) as t(product_code text,pool_key text,qty numeric,value_usd numeric) loop
  if nullif(x.product_code,'') is null or x.pool_key is distinct from 'GOOD' or x.qty is null or x.qty<0 or x.qty<>round(x.qty,6)
   or x.value_usd is null or x.value_usd<0 or x.value_usd<>round(x.value_usd,6) or (x.qty=0 and x.value_usd<>0)
   or pools ? x.product_code then raise exception 'Invalid or duplicate opening GOOD pool';end if;
  pools:=jsonb_set(pools,array[x.product_code],jsonb_build_object('qty',x.qty,'value',x.value_usd));
 end loop;
 for x in select * from jsonb_to_recordset(p_open_lots) as t(product_code text,pool_key text,scope_key text,expiry_date date,qty numeric) loop
  k:=jsonb_build_array(x.product_code,x.scope_key,x.expiry_date)::text;
  if nullif(x.product_code,'') is null or x.pool_key is distinct from 'GOOD' or not pools ? x.product_code or coalesce(x.scope_key,'') !~ '^[WB]:.+$'
   or (x.expiry_date is not null and not isfinite(x.expiry_date)) or x.qty is null or x.qty<0 or x.qty<>round(x.qty,6) or lots ? k
   then raise exception 'Invalid or duplicate opening lot';end if;
  lots:=jsonb_set(lots,array[k],to_jsonb(x.qty));
 end loop;
 for x in select key,value from jsonb_each(pools) loop
  select coalesce(sum(value::text::numeric),0) into qsum from jsonb_each(lots) where key::jsonb->>0=x.key;
  if qsum<>(x.value->>'qty')::numeric then raise exception 'Opening scope/expiry total mismatch: %',x.key;end if;
 end loop;
 for x in select * from jsonb_to_recordset(p_legacy_basis) as t(original_sale_id text,product_code text,remaining_qty numeric,remaining_value_usd numeric) loop
  if nullif(x.original_sale_id,'') is null or nullif(x.product_code,'') is null or basis ? x.original_sale_id
   or x.remaining_qty is null or x.remaining_qty<=0 or x.remaining_value_usd is null or x.remaining_value_usd<0
   or x.remaining_qty<>round(x.remaining_qty,6) or x.remaining_value_usd<>round(x.remaining_value_usd,6) then raise exception 'Invalid original legacy sale basis';end if;
  basis:=jsonb_set(basis,array[x.original_sale_id],jsonb_build_object('code',x.product_code,'qty',x.remaining_qty,'value',x.remaining_value_usd,'returnedQty',0,'returnedValue',0));
 end loop;

 -- Late pre-cutover SALE or PURCHASE: source identity, exact historical basis
 -- and verified lot provenance must come from the real authorized writer,
 -- not a user-supplied cost. A physical count overlap must be resolved first.
 -- Inputs are cumulative corrections to the original approved opening; never
 -- apply them to an already revised opening a second time.
 for a in select * from jsonb_to_recordset(p_legacy_changes) as t(
   event_id text,kind text,product_code text,business_date date,qty numeric,
   source_scope text,target_scope text,source_expiry date,target_expiry date,value_usd numeric)
   order by business_date,event_id loop
  if nullif(a.event_id,'') is null or seen ? a.event_id or basis ? a.event_id
   or nullif(a.product_code,'') is null or a.business_date is null or not isfinite(a.business_date) or a.business_date>=p_cutover
   or a.qty is null or a.qty<=0 or a.qty<>round(a.qty,6) or a.value_usd is null or a.value_usd<0 or a.value_usd<>round(a.value_usd,6)
   or (a.source_expiry is not null and not isfinite(a.source_expiry)) or (a.target_expiry is not null and not isfinite(a.target_expiry))
   then raise exception 'Invalid or duplicate historical correction';end if;
  seen:=jsonb_set(seen,array[a.event_id],'true');
  q:=coalesce((pools->a.product_code->>'qty')::numeric,0);v:=coalesce((pools->a.product_code->>'value')::numeric,0);
  if a.kind='SALE' then
   if coalesce(a.source_scope,'') !~ '^[WB]:.+$' or a.target_scope is not null or a.target_expiry is not null
    then raise exception 'Historical sale requires verified source scope and expiry';end if;
   sk:=jsonb_build_array(a.product_code,a.source_scope,a.source_expiry)::text;
   lq:=coalesce((lots->>sk)::numeric,0);
   if lq<a.qty or q<a.qty or v<a.value_usd or (q=a.qty and v<>a.value_usd)
    then raise exception 'Historical opening lot/value insufficient: %',a.event_id;end if;
   lots:=jsonb_set(lots,array[sk],to_jsonb(lq-a.qty));q:=q-a.qty;v:=v-a.value_usd;
   basis:=jsonb_set(basis,array[a.event_id],jsonb_build_object('code',a.product_code,'qty',a.qty,'value',a.value_usd,'returnedQty',0,'returnedValue',0));
  elsif a.kind='PURCHASE_RECEIPT' then
   if coalesce(a.target_scope,'') !~ '^[WB]:.+$' or a.source_scope is not null or a.source_expiry is not null
    then raise exception 'Historical receipt requires verified target scope and expiry';end if;
   tk:=jsonb_build_array(a.product_code,a.target_scope,a.target_expiry)::text;
   lots:=jsonb_set(lots,array[tk],to_jsonb(coalesce((lots->>tk)::numeric,0)+a.qty));q:=q+a.qty;v:=v+a.value_usd;
  else raise exception 'Unsupported historical correction class: %',a.kind;end if;
  pools:=jsonb_set(pools,array[a.product_code],jsonb_build_object('qty',q,'value',v));
 end loop;
 opening:=pools;opening_lots:=lots;

 -- Preserve V2 posting chronology rather than sorting by backdated document
 -- dates. Reject ambiguous same-SKU timestamp ties until durable event ordering
 -- is added at posting time. Business date still assigns COGS to the period.
 if exists(select 1 from jsonb_to_recordset(p_events) as t(product_code text,posted_at timestamptz) group by t.product_code,t.posted_at having count(*)>1)
 then raise exception 'Ambiguous same-SKU posting order; explicit source sequence required';end if;
 for a in select * from jsonb_to_recordset(p_events) as t(event_id text,kind text,product_code text,business_date date,posted_at timestamptz,
     qty numeric,source_pool text,source_scope text,source_expiry date,target_pool text,target_scope text,target_expiry date,
     value_usd numeric,original_sale_id text)
     order by posted_at,event_id loop
  if nullif(a.event_id,'') is null or seen ? a.event_id or basis ? a.event_id or a.business_date is null or a.business_date<p_cutover
   or not isfinite(a.business_date) or a.posted_at is null or not isfinite(a.posted_at) or nullif(a.product_code,'') is null
   or a.qty is null or a.qty<=0 or a.qty<>round(a.qty,6) or a.value_usd is null or a.value_usd<0 or a.value_usd<>round(a.value_usd,6)
   or (a.source_pool is not null and a.source_pool<>'GOOD') or (a.target_pool is not null and a.target_pool<>'GOOD')
   or (a.source_expiry is not null and not isfinite(a.source_expiry)) or (a.target_expiry is not null and not isfinite(a.target_expiry))
   then raise exception 'Invalid or unsupported replay event: %',a.event_id;end if;
  seen:=jsonb_set(seen,array[a.event_id],'true');
  q:=coalesce((pools->a.product_code->>'qty')::numeric,0);v:=coalesce((pools->a.product_code->>'value')::numeric,0);
  sk:=jsonb_build_array(a.product_code,a.source_scope,a.source_expiry)::text;
  tk:=jsonb_build_array(a.product_code,a.target_scope,a.target_expiry)::text;
  val:=null;
  if a.kind in ('PURCHASE_RECEIPT','FREE_RECEIPT') then
   if a.source_pool is not null or a.source_scope is not null or a.source_expiry is not null or a.target_pool is distinct from 'GOOD'
    or coalesce(a.target_scope,'') !~ '^[WB]:.+$' or (a.kind='FREE_RECEIPT' and a.value_usd<>0) or a.original_sale_id is not null
    then raise exception 'Invalid receipt %',a.event_id;end if;
   val:=a.value_usd;q:=q+a.qty;v:=v+val;lots:=jsonb_set(lots,array[tk],to_jsonb(coalesce((lots->>tk)::numeric,0)+a.qty));
  elsif a.kind in ('SALE','TRANSFER','EXPIRY_ADJUST') then
   if a.source_pool is distinct from 'GOOD' or coalesce(a.source_scope,'') !~ '^[WB]:.+$' or a.original_sale_id is not null then raise exception 'Invalid source %',a.event_id;end if;
   if a.kind='SALE' and (a.target_pool is not null or a.target_scope is not null or a.target_expiry is not null) then raise exception 'Invalid sale outflow';end if;
   if a.kind<>'SALE' and (a.target_pool is distinct from 'GOOD' or coalesce(a.target_scope,'') !~ '^[WB]:.+$'
    or (a.kind='TRANSFER' and (a.source_scope=a.target_scope or a.source_expiry is distinct from a.target_expiry))
    or (a.kind='EXPIRY_ADJUST' and (a.source_scope<>a.target_scope or a.source_expiry is not distinct from a.target_expiry))) then raise exception 'Invalid transfer or expiry correction';end if;
   lq:=coalesce((lots->>sk)::numeric,0);
   if q<a.qty or lq<a.qty then raise exception 'Revised stock unavailable at source/expiry: %',a.event_id;end if;
   val:=case when q=a.qty then v else round(v*a.qty/q,6) end;
   lots:=jsonb_set(lots,array[sk],to_jsonb(lq-a.qty));
   if a.kind='SALE' then
    q:=q-a.qty;v:=v-val;
    basis:=jsonb_set(basis,array[a.event_id],jsonb_build_object('code',a.product_code,'qty',a.qty,'value',val,'returnedQty',0,'returnedValue',0));
   else
    lots:=jsonb_set(lots,array[tk],to_jsonb(coalesce((lots->>tk)::numeric,0)+a.qty));
   end if;
  elsif a.kind='SALE_REVERSAL' then
   if a.source_pool is not null or a.source_scope is not null or a.source_expiry is not null or a.target_pool is distinct from 'GOOD'
    or coalesce(a.target_scope,'') !~ '^[WB]:.+$' or a.original_sale_id is null or not basis ? a.original_sale_id
    or basis->a.original_sale_id->>'code' is distinct from a.product_code then raise exception 'Missing reversal basis: %',a.event_id;end if;
   oq:=(basis->a.original_sale_id->>'qty')::numeric;ov:=(basis->a.original_sale_id->>'value')::numeric;
   prevq:=(basis->a.original_sale_id->>'returnedQty')::numeric;prevv:=(basis->a.original_sale_id->>'returnedValue')::numeric;
   newq:=prevq+a.qty;
   if newq>oq then raise exception 'Reversal exceeds original quantity';end if;
   newv:=case when newq=oq then ov else round(ov*newq/oq,6) end;
   val:=newv-prevv;
   basis:=jsonb_set(basis,array[a.original_sale_id,'returnedQty'],to_jsonb(newq));
   basis:=jsonb_set(basis,array[a.original_sale_id,'returnedValue'],to_jsonb(newv));
   q:=q+a.qty;v:=v+val;lots:=jsonb_set(lots,array[tk],to_jsonb(coalesce((lots->>tk)::numeric,0)+a.qty));
  else raise exception 'Unsupported dependent valuation event: % / %',a.kind,a.event_id;end if;
  if q<0 or v<0 or (q=0 and v<>0) then raise exception 'Invalid revised balance';end if;
  pools:=jsonb_set(pools,array[a.product_code],jsonb_build_object('qty',q,'value',v));
  costs:=jsonb_set(costs,array[a.event_id],jsonb_build_object('value',val,'cogs',case when a.kind='SALE' then val when a.kind='SALE_REVERSAL' then -val else 0 end));
  if a.kind in ('SALE','SALE_REVERSAL') then
   month_key:=jsonb_build_array(date_trunc('month',a.business_date::timestamp)::date,a.product_code)::text;
   month_cogs:=jsonb_set(month_cogs,array[month_key],to_jsonb(coalesce((month_cogs->>month_key)::numeric,0)+case when a.kind='SALE' then val else -val end));
  end if;
 end loop;
 for x in select key,value from jsonb_each(pools) loop
  select coalesce(sum(value::text::numeric),0) into qsum from jsonb_each(lots) where key::jsonb->>0=x.key;
  if qsum<>(x.value->>'qty')::numeric then raise exception 'Revised scope/expiry total mismatch: %',x.key;end if;
 end loop;
 return jsonb_build_object('opening',opening,'openingLots',opening_lots,'closing',pools,'closingLots',lots,'events',costs,'saleBasis',basis,'monthlyCOGS',month_cogs);
end $$;
revoke execute on function bb_accounting_period.project_good(date,jsonb,jsonb,jsonb,jsonb,jsonb) from public,anon,authenticated;
