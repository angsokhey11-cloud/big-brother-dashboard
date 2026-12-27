-- BIG BROTHER inventory V2 candidate. NOT a production migration.
-- No existing tables, functions, triggers or records are changed.
-- All functions are internal. Existing authorized RPCs must call them atomically
-- in a later integration changeset. Do not expose this schema via PostgREST.
begin;
create schema bb_inventory_v2;
revoke all on schema bb_inventory_v2 from public, anon, authenticated;
create table bb_inventory_v2.control (
 singleton boolean primary key default true check(singleton),
 enabled boolean not null default false,
 cutover date,
 locked_through date,
 snapshot_ref text,
 check(not enabled or (cutover is not null and nullif(snapshot_ref,'') is not null)),
 check(locked_through is null or cutover is null or locked_through>=cutover-1)
);
insert into bb_inventory_v2.control default values;
create table bb_inventory_v2.pool (
 product_code text not null check(btrim(product_code)<>''),
 pool_key text not null check(pool_key='GOOD' or pool_key like 'D:%'),
 qty numeric(24,6) not null check(qty>=0),
 value_usd numeric(24,6) not null check(value_usd>=0),
 primary key(product_code,pool_key),
 check(qty>0 or value_usd=0)
);
create table bb_inventory_v2.lot (
 product_code text not null,
 pool_key text not null,
 scope_key text not null check(scope_key ~ '^[WBD]:.+$'),
 expiry_key date not null,
 qty numeric(24,6) not null check(qty>=0),
 primary key(product_code,pool_key,scope_key,expiry_key),
 foreign key(product_code,pool_key) references bb_inventory_v2.pool,
 check((pool_key='GOOD' and left(scope_key,2) in ('W:','B:')) or (pool_key like 'D:%' and left(scope_key,2)='D:')),
 check(expiry_key <> '-infinity'::date)
);
-- Infinity is an internal key for unknown expiry, never a fabricated date.
create table bb_inventory_v2.event (
 event_id text primary key check(btrim(event_id)<>''),
 kind text not null check(kind in ('PURCHASE_RECEIPT','FREE_RECEIPT','SALE','SALE_REVERSAL','TRANSFER','EXPIRY_ADJUST','DAMAGE','DAMAGE_WRITE_OFF','DAMAGE_RECOVER','STAFF_ALLOWANCE','SUPPLIER_RETURN','SWAP_OUT','SWAP_IN','DAMAGE_CLAIM_OUT','CLAIM_RECEIPT','BORROW_RECEIPT','BORROW_RETURN')),
 product_code text not null,
 business_date date not null,
 posted_at timestamptz not null default clock_timestamp(),
 actor_id text not null check(btrim(actor_id)<>''),
 request jsonb not null,
 request_ref text not null,
 qty numeric(24,6) not null check(qty>0),
 source_pool text,
 source_scope text,
 source_expiry date,
 target_pool text,
 target_scope text,
 target_expiry date,
 value_usd numeric(24,6) not null check(value_usd>=0),
 cogs_usd numeric(24,6) not null,
 expense_usd numeric(24,6) not null,
 original_sale_id text,
 check(cogs_usd=case when kind='SALE' then value_usd when kind='SALE_REVERSAL' then -value_usd else 0 end),
 check(expense_usd=case when kind in ('DAMAGE_WRITE_OFF','STAFF_ALLOWANCE') then value_usd else 0 end),
 check((kind='SALE_REVERSAL')=(original_sale_id is not null))
);
create index on bb_inventory_v2.event(product_code,business_date);
create index on bb_inventory_v2.event(original_sale_id) where original_sale_id is not null;
-- Approved pre-cutover reversal basis: seeded from documented original costs
-- LESS prior reversals; not populated by this candidate.
create table bb_inventory_v2.legacy_sale_basis (
 original_sale_id text primary key,
 product_code text not null,
 remaining_qty numeric(24,6) not null check(remaining_qty>0),
 remaining_value_usd numeric(24,6) not null check(remaining_value_usd>=0),
 source_ref text not null check(btrim(source_ref)<>'')
);
alter table bb_inventory_v2.control enable row level security;
alter table bb_inventory_v2.pool enable row level security;
alter table bb_inventory_v2.lot enable row level security;
alter table bb_inventory_v2.event enable row level security;
alter table bb_inventory_v2.legacy_sale_basis enable row level security;
revoke all on all tables in schema bb_inventory_v2 from public, anon, authenticated;
create function bb_inventory_v2.assert_balanced() returns void
language plpgsql security invoker set search_path='' as $$
begin
 if exists(select 1 from bb_inventory_v2.pool p left join
 (select product_code,pool_key,sum(qty) q from bb_inventory_v2.lot group by 1,2) l using(product_code,pool_key)
 where p.qty<>coalesce(l.q,0)) then raise exception 'Pool/expiry quantity mismatch';end if;
end $$;
-- Internal posting contract. Actor, identity and original document reference
-- must be established by a trusted permission-checked RPC, not client claims.
-- All amounts USD; acquisition value must be explicit. Source/target expiry
-- null is explicitly unknown. Expiry selection / FEFO planner stays upstream.
create function bb_inventory_v2.post(
 p_event_id text,p_kind text,p_code text,p_day date,p_actor text,p_ref text,
 p_qty numeric,p_from text default null,p_to text default null,
 p_from_expiry date default null,p_to_expiry date default null,
 p_value numeric default null,p_damage_pool text default null,p_original_sale text default null
) returns bb_inventory_v2.event
language plpgsql security invoker set search_path='' as $$
declare
 cfg bb_inventory_v2.control%rowtype; old bb_inventory_v2.event%rowtype;
 result bb_inventory_v2.event%rowtype; original bb_inventory_v2.event%rowtype;
 legacy bb_inventory_v2.legacy_sale_basis%rowtype; pool bb_inventory_v2.pool%rowtype;
 req jsonb; source_key text; target_key text; val numeric; available numeric;
 returned_q numeric; returned_v numeric; basis_q numeric; basis_v numeric;
 fdate date:=coalesce(p_from_expiry,'infinity'::date); tdate date:=coalesce(p_to_expiry,'infinity'::date);
 cogs numeric:=0; expense numeric:=0;
begin
 if nullif(btrim(p_event_id),'') is null or nullif(btrim(p_code),'') is null or nullif(btrim(p_actor),'') is null or nullif(btrim(p_ref),'') is null
 or p_qty is null or p_qty<=0 or p_qty<>round(p_qty,6) or p_qty>=1e15 or p_day is null or not isfinite(p_day)
 or (p_from_expiry is not null and not isfinite(p_from_expiry))
 or (p_to_expiry is not null and not isfinite(p_to_expiry))
 or (p_value is not null and (p_value<0 or p_value<>round(p_value,6) or p_value>=1e15))
 then raise exception 'Invalid inventory posting';end if;
 req:=jsonb_build_object('kind',p_kind,'product',p_code,'day',p_day,'actor',p_actor,'reference',p_ref,'qty',p_qty,
 'from',p_from,'to',p_to,'fromExpiry',p_from_expiry,'toExpiry',p_to_expiry,'value',p_value,'damagePool',p_damage_pool,'originalSale',p_original_sale);
 -- Serialize same request IDs and all changes to one SKU. Integrations issuing
 -- multi-SKU documents must acquire SKU locks in sorted order first.
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-request:'||p_event_id,0));
 select * into old from bb_inventory_v2.event where event_id=p_event_id;
 if found then
   if old.request<>req then raise exception 'Inventory request ID reused with different data';end if;
   return old;
 end if;
 select * into cfg from bb_inventory_v2.control where singleton for share;
 if not cfg.enabled then raise exception 'Inventory V2 is not activated';end if;
 if p_day<cfg.cutover or (cfg.locked_through is not null and p_day<=cfg.locked_through) then raise exception 'Inventory period locked';end if;
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||p_code,0));
 case p_kind
 when 'PURCHASE_RECEIPT','FREE_RECEIPT','SWAP_IN','CLAIM_RECEIPT','BORROW_RECEIPT' then
   if p_from is not null or p_to is null or p_value is null or (p_kind='FREE_RECEIPT' and p_value<>0) then raise exception 'Explicit acquisition cost required';end if;
   target_key:='GOOD'; val:=p_value;
 when 'SALE','STAFF_ALLOWANCE','SWAP_OUT','BORROW_RETURN' then
   if p_from is null or p_to is not null then raise exception 'Invalid inventory outflow';end if;
   source_key:='GOOD';
 when 'SUPPLIER_RETURN','DAMAGE_CLAIM_OUT' then
   if p_from is null or p_to is not null then raise exception 'Invalid supplier return';end if;
   if p_kind='DAMAGE_CLAIM_OUT' and (p_damage_pool is null or left(p_damage_pool,2)<>'D:') then raise exception 'Documented damage pool required';end if;
   source_key:=coalesce(p_damage_pool,'GOOD');
 when 'TRANSFER','EXPIRY_ADJUST' then
   if p_from is null or p_to is null or (p_kind='TRANSFER' and (p_from=p_to or fdate<>tdate))
   or (p_kind='EXPIRY_ADJUST' and (p_from<>p_to or fdate=tdate)) then raise exception 'Invalid transfer or expiry correction';end if;
   source_key:=coalesce(p_damage_pool,'GOOD');target_key:=source_key;
 when 'DAMAGE' then
   if p_from is null or p_to is null or left(p_to,2)<>'D:' or fdate<>tdate then raise exception 'Invalid damage movement';end if;
   source_key:='GOOD';target_key:='D:'||p_event_id;
 when 'DAMAGE_WRITE_OFF','DAMAGE_RECOVER' then
   if p_from is null or p_damage_pool is null or left(p_damage_pool,2)<>'D:' or (p_kind='DAMAGE_WRITE_OFF' and p_to is not null) or (p_kind='DAMAGE_RECOVER' and p_to is null) then raise exception 'Documented damage pool required';end if;
   source_key:=p_damage_pool;
   if p_kind='DAMAGE_RECOVER' then target_key:='GOOD';end if;
 when 'SALE_REVERSAL' then
   if p_from is not null or p_to is null or p_original_sale is null then raise exception 'Original sale required';end if;
   target_key:='GOOD';
   select * into original from bb_inventory_v2.event where event_id=p_original_sale;
   if found then
     if original.kind<>'SALE' or original.product_code<>p_code or p_day<original.business_date then raise exception 'Invalid original sale';end if;
     basis_q:=original.qty; basis_v:=original.value_usd;
   else
     select * into legacy from bb_inventory_v2.legacy_sale_basis where original_sale_id=p_original_sale;
     if not found or legacy.product_code<>p_code then raise exception 'Missing approved original COGS';end if;
     basis_q:=legacy.remaining_qty;basis_v:=legacy.remaining_value_usd;
   end if;
   select coalesce(sum(qty),0),coalesce(sum(value_usd),0) into returned_q,returned_v from bb_inventory_v2.event where original_sale_id=p_original_sale;
   if returned_q+p_qty>basis_q then raise exception 'Reversal exceeds original sale quantity';end if;
   val:=case when returned_q+p_qty=basis_q then basis_v-returned_v else round(basis_v*(returned_q+p_qty)/basis_q,6)-returned_v end;
 else raise exception 'Unsupported inventory event %',p_kind;
 end case;
 if p_kind not in ('PURCHASE_RECEIPT','FREE_RECEIPT','SWAP_IN','CLAIM_RECEIPT','BORROW_RECEIPT') and p_value is not null then raise exception 'Manual cost is forbidden for this event';end if;
 if p_kind<>'SALE_REVERSAL' and p_original_sale is not null then raise exception 'Unexpected original sale';end if;
 if p_damage_pool is not null and p_kind not in ('TRANSFER','EXPIRY_ADJUST','DAMAGE_WRITE_OFF','DAMAGE_RECOVER','SUPPLIER_RETURN','DAMAGE_CLAIM_OUT') then raise exception 'Unexpected damage pool';end if;
 if source_key is not null then
   select * into pool from bb_inventory_v2.pool where product_code=p_code and pool_key=source_key for update;
   if not found or pool.qty<p_qty then raise exception 'Insufficient inventory pool';end if;
   select qty into available from bb_inventory_v2.lot where product_code=p_code and pool_key=source_key and scope_key=p_from and expiry_key=fdate for update;
   if not found or available<p_qty then raise exception 'Insufficient quantity at selected scope/expiry';end if;
   val:=case when pool.qty=p_qty then pool.value_usd else round(pool.value_usd*p_qty/pool.qty,6) end;
   update bb_inventory_v2.lot set qty=qty-p_qty where product_code=p_code and pool_key=source_key and scope_key=p_from and expiry_key=fdate;
   if source_key is distinct from target_key then
     update bb_inventory_v2.pool set qty=qty-p_qty,value_usd=value_usd-val where product_code=p_code and pool_key=source_key;
   end if;
 end if;
 if val is null or val<0 then raise exception 'Missing documented carrying value';end if;
 if target_key is not null then
   if source_key is distinct from target_key then
     insert into bb_inventory_v2.pool values(p_code,target_key,p_qty,val)
     on conflict(product_code,pool_key) do update set qty=bb_inventory_v2.pool.qty+excluded.qty,value_usd=bb_inventory_v2.pool.value_usd+excluded.value_usd;
   end if;
   insert into bb_inventory_v2.lot values(p_code,target_key,p_to,tdate,p_qty)
   on conflict(product_code,pool_key,scope_key,expiry_key) do update set qty=bb_inventory_v2.lot.qty+excluded.qty;
 end if;
 cogs:=case when p_kind='SALE' then val when p_kind='SALE_REVERSAL' then -val else 0 end;
 expense:=case when p_kind in ('DAMAGE_WRITE_OFF','STAFF_ALLOWANCE') then val else 0 end;
 insert into bb_inventory_v2.event(event_id,kind,product_code,business_date,actor_id,request,request_ref,qty,source_pool,source_scope,source_expiry,target_pool,target_scope,target_expiry,value_usd,cogs_usd,expense_usd,original_sale_id)
 values(p_event_id,p_kind,p_code,p_day,p_actor,req,p_ref,p_qty,source_key,p_from,p_from_expiry,target_key,p_to,p_to_expiry,val,cogs,expense,p_original_sale) returning * into result;
 if exists(select 1 from bb_inventory_v2.pool p where p.product_code=p_code and p.qty<>coalesce((select sum(qty) from bb_inventory_v2.lot l where l.product_code=p.product_code and l.pool_key=p.pool_key),0)) then raise exception 'Inventory quantity conservation failure';end if;
 return result;
end $$;
create function bb_inventory_v2.cogs(p_from date,p_until date)
returns table(product_code text,net_qty numeric,cogs_usd numeric,sale_average_cost numeric)
language sql stable security invoker set search_path='' as $$
 select e.product_code,sum(case when e.kind='SALE' then e.qty else -e.qty end),
 sum(e.cogs_usd),case when sum(case when e.kind='SALE' then e.qty else -e.qty end)>0
 then round(sum(e.cogs_usd)/sum(case when e.kind='SALE' then e.qty else -e.qty end),6) end
 from bb_inventory_v2.event e where e.kind in ('SALE','SALE_REVERSAL') and e.business_date>=p_from and e.business_date<p_until group by e.product_code
$$;
-- Approved opening snapshot loader. It cannot activate the engine and it is
-- never callable by app roles. It requires a fully verified snapshot reference.
create function bb_inventory_v2.seed_opening(
 p_cutover date,p_snapshot_ref text,p_pools jsonb,p_lots jsonb,p_legacy jsonb default '[]'::jsonb
) returns void language plpgsql security invoker set search_path='' as $$
declare cfg bb_inventory_v2.control%rowtype;
begin
 select * into cfg from bb_inventory_v2.control where singleton for update;
 if cfg.enabled or cfg.snapshot_ref is not null or exists(select 1 from bb_inventory_v2.pool)
 or exists(select 1 from bb_inventory_v2.event) or exists(select 1 from bb_inventory_v2.legacy_sale_basis)
 then raise exception 'Opening already initialized';end if;
 if p_cutover is null or not isfinite(p_cutover) or nullif(btrim(p_snapshot_ref),'') is null
 or jsonb_typeof(p_pools) is distinct from 'array' or jsonb_typeof(p_lots) is distinct from 'array'
 or jsonb_typeof(p_legacy) is distinct from 'array'
 then raise exception 'Invalid approved opening';end if;
 if exists(select 1 from jsonb_to_recordset(p_pools) as x(product_code text,pool_key text,qty numeric,value_usd numeric)
 where qty is null or qty<>round(qty,6) or value_usd is null or value_usd<>round(value_usd,6))
 or exists(select 1 from jsonb_to_recordset(p_lots) as x(product_code text,pool_key text,scope_key text,expiry_date date,qty numeric)
 where qty is null or qty<>round(qty,6) or (expiry_date is not null and not isfinite(expiry_date)))
 or exists(select 1 from jsonb_to_recordset(p_legacy) as x(original_sale_id text,product_code text,remaining_qty numeric,remaining_value_usd numeric,source_ref text)
 where remaining_qty is null or remaining_qty<>round(remaining_qty,6) or remaining_value_usd is null or remaining_value_usd<>round(remaining_value_usd,6))
 then raise exception 'Invalid opening precision or expiry';end if;
 insert into bb_inventory_v2.pool select product_code,pool_key,qty,value_usd from jsonb_to_recordset(p_pools) as x(product_code text,pool_key text,qty numeric,value_usd numeric);
 insert into bb_inventory_v2.lot select product_code,pool_key,scope_key,coalesce(expiry_date,'infinity'::date),qty
 from jsonb_to_recordset(p_lots) as x(product_code text,pool_key text,scope_key text,expiry_date date,qty numeric);
 insert into bb_inventory_v2.legacy_sale_basis select * from jsonb_to_recordset(p_legacy) as x(original_sale_id text,product_code text,remaining_qty numeric,remaining_value_usd numeric,source_ref text);
 perform bb_inventory_v2.assert_balanced();
 update bb_inventory_v2.control set cutover=p_cutover,locked_through=p_cutover-1,snapshot_ref=p_snapshot_ref where singleton;
end $$;
-- Select candidate physical lots in FEFO order; unresolved/unknown dates last.
-- This is a plan, not a reservation; post() revalidates each actual lot.
create function bb_inventory_v2.plan_issue(p_code text,p_scope text,p_qty numeric,p_day date,p_allow_expired boolean default false)
returns table(expiry_date date,qty numeric)
language plpgsql stable security invoker set search_path='' as $$
begin
 if p_qty is null or p_qty<=0 or p_qty<>round(p_qty,6) or p_day is null or not isfinite(p_day)
 or p_allow_expired is null then raise exception 'Invalid issue plan';end if;
 if p_qty>coalesce((select sum(l.qty) from bb_inventory_v2.lot l where l.product_code=p_code and l.pool_key='GOOD' and l.scope_key=p_scope and (p_allow_expired or l.expiry_key>=p_day)),0)
 then raise exception 'Insufficient eligible expiry quantity';end if;
 return query
 with ranked as (
 select l.expiry_key,l.qty,coalesce(sum(l.qty) over(order by l.expiry_key rows between unbounded preceding and 1 preceding),0) previous
 from bb_inventory_v2.lot l where l.product_code=p_code and l.pool_key='GOOD' and l.scope_key=p_scope and l.qty>0 and (p_allow_expired or l.expiry_key>=p_day)
 )
 select nullif(r.expiry_key,'infinity'::date),least(r.qty,p_qty-r.previous) from ranked r where r.previous<p_qty order by r.expiry_key;
end $$;
create function bb_inventory_v2.protect_event() returns trigger language plpgsql security invoker set search_path='' as $$
begin raise exception 'Inventory postings are append-only; use an approved correction';end $$;
create trigger inventory_event_immutable before update or delete on bb_inventory_v2.event for each row execute function bb_inventory_v2.protect_event();
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
-- No activation function or grants are intentionally included.
commit;
