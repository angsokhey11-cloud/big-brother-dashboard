-- Candidate accounting workflows. Private, disabled until explicit cutover.
-- No app-callable endpoints. Authorizing legacy adapters still required.
begin;
create table bb_inventory_v2.advanced_document (
 document_id text primary key check(btrim(document_id)<>''),
 kind text not null check(kind in ('SWAP','DAMAGE_CLAIM','CLAIM_RECEIPT','CLAIM_WRITEOFF','BORROW','BORROW_RETURN')),
 request jsonb not null,
 business_date date not null,
 value_usd numeric(24,6) not null check(value_usd>=0)
);
create table bb_inventory_v2.obligation (
 obligation_id text primary key references bb_inventory_v2.advanced_document,
 kind text not null check(kind in ('EXCHANGE','WRITEOFF','RECOVERY','BORROW')),
 product_code text not null,
 qty numeric(24,6) not null check(qty>0),
 value_usd numeric(24,6) not null check(value_usd>=0),
 source_ref text not null check(btrim(source_ref)<>''),
 source_event text not null unique references bb_inventory_v2.event
);
create table bb_inventory_v2.obligation_settlement (
 document_id text primary key references bb_inventory_v2.advanced_document,
 obligation_id text not null references bb_inventory_v2.obligation,
 qty numeric(24,6) not null check(qty>0),
 basis_usd numeric(24,6) not null check(basis_usd>=0),
 actual_usd numeric(24,6) not null check(actual_usd>=0),
 difference_usd numeric(24,6) generated always as (actual_usd-basis_usd) stored,
 event_id text unique references bb_inventory_v2.event,
 expense_id text
);
alter table bb_inventory_v2.advanced_document enable row level security;
alter table bb_inventory_v2.obligation enable row level security;
alter table bb_inventory_v2.obligation_settlement enable row level security;
revoke all on bb_inventory_v2.advanced_document,bb_inventory_v2.obligation,bb_inventory_v2.obligation_settlement from public,anon,authenticated;
create trigger advanced_document_immutable before update or delete on bb_inventory_v2.advanced_document for each row execute function bb_inventory_v2.protect_event();
create trigger obligation_immutable before update or delete on bb_inventory_v2.obligation for each row execute function bb_inventory_v2.protect_event();
create trigger settlement_immutable before update or delete on bb_inventory_v2.obligation_settlement for each row execute function bb_inventory_v2.protect_event();

-- Request lock first; retries return persisted exact amounts, not today's cost.
create function bb_inventory_v2.advanced_begin(p_id text,p_kind text,p_request jsonb,p_day date)
returns numeric language plpgsql security invoker set search_path='' as $$
declare d bb_inventory_v2.advanced_document%rowtype; cfg bb_inventory_v2.control%rowtype;
begin
 if nullif(btrim(p_id),'') is null or p_request is null or p_day is null or not isfinite(p_day) then raise exception 'Invalid document';end if;
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-advanced:'||p_id,0));
 select * into d from bb_inventory_v2.advanced_document where document_id=p_id;
 if found then
  if d.kind<>p_kind or d.request<>p_request or d.business_date<>p_day then raise exception 'Advanced document ID reused';end if;
  return d.value_usd;
 end if;
 select * into cfg from bb_inventory_v2.control where singleton for share;
 if not cfg.enabled then raise exception 'Inventory V2 is not activated';end if;
 if p_day<cfg.cutover or (cfg.locked_through is not null and p_day<=cfg.locked_through) then raise exception 'Inventory period locked';end if;
 return null;
end $$;

-- Equal-quantity stock swap. Each outgoing line consumes its own SKU's
-- carrying value. Incoming lines split total exact value by quantity, using
-- cumulative rounding (last line receives residual). No COGS, profit or expense.
-- Scope and expiry must be explicitly verified by the authorized caller.
create function bb_inventory_v2.post_swap(p_id text,p_day date,p_actor text,p_scope text,p_out jsonb,p_in jsonb)
returns numeric language plpgsql security invoker set search_path='' as $$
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
end $$;

-- Convert held damaged inventory into a separately tracked nonphysical
-- obligation. The disposal itself is not an expense or sale. One claim per
-- actual damage pool/expiry allocation (adapter groups a clearance document).
create function bb_inventory_v2.open_damage_claim(p_id text,p_kind text,p_day date,p_actor text,p_code text,p_scope text,p_pool text,p_expiry date,p_qty numeric,p_clearance text)
returns numeric language plpgsql security invoker set search_path='' as $$
declare req jsonb:=jsonb_build_array(p_kind,p_actor,p_code,p_scope,p_pool,p_expiry,p_qty,p_clearance);
 prev numeric;e bb_inventory_v2.event%rowtype;
begin
 prev:=bb_inventory_v2.advanced_begin(p_id,'DAMAGE_CLAIM',req,p_day);if prev is not null then return prev;end if;
 if p_kind is null or nullif(btrim(p_clearance),'') is null or p_kind not in ('EXCHANGE','WRITEOFF','RECOVERY') or p_scope is null or p_scope not like 'D:%' then raise exception 'Invalid damage claim';end if;
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-clearance:'||p_clearance,0));
 if exists(select 1 from bb_inventory_v2.writeoff_link where clearance_transaction_id=p_clearance) then raise exception 'Clearance already written off';end if;
 e:=bb_inventory_v2.post(jsonb_build_array('advanced',p_id,1)::text,'DAMAGE_CLAIM_OUT',p_code,p_day,p_actor,p_id,p_qty,p_scope,null,p_expiry,null,null,p_pool);
 insert into bb_inventory_v2.advanced_document values(p_id,'DAMAGE_CLAIM',req,p_day,e.value_usd);
 insert into bb_inventory_v2.obligation values(p_id,p_kind,p_code,p_qty,e.value_usd,p_clearance,e.event_id);
 return e.value_usd;
end $$;

-- Open an in-kind borrowed stock liability using the documented, approved
-- acquisition basis supplied by the trusted borrow adapter, not a user price.
create function bb_inventory_v2.open_borrow(p_id text,p_day date,p_actor text,p_code text,p_scope text,p_expiry date,p_qty numeric,p_basis numeric,p_source_ref text)
returns numeric language plpgsql security invoker set search_path='' as $$
declare req jsonb:=jsonb_build_array(p_actor,p_code,p_scope,p_expiry,p_qty,p_basis,p_source_ref);
 prev numeric;e bb_inventory_v2.event%rowtype;
begin
 prev:=bb_inventory_v2.advanced_begin(p_id,'BORROW',req,p_day);if prev is not null then return prev;end if;
 if nullif(btrim(p_source_ref),'') is null or p_scope is null or p_scope not like 'B:_%' then raise exception 'Approved borrow source required';end if;
 e:=bb_inventory_v2.post(jsonb_build_array('advanced',p_id,1)::text,'BORROW_RECEIPT',p_code,p_day,p_actor,p_id,p_qty,null,p_scope,null,p_expiry,p_basis);
 insert into bb_inventory_v2.advanced_document values(p_id,'BORROW',req,p_day,e.value_usd);
 insert into bb_inventory_v2.obligation values(p_id,'BORROW',p_code,p_qty,e.value_usd,p_source_ref,e.event_id);
 return e.value_usd;
end $$;

-- Lock original obligation, compute residual exactly, prohibit over-clearance.
create function bb_inventory_v2.settlement_basis(p_obligation text,p_kind text,p_qty numeric,p_day date)
returns numeric language plpgsql security invoker set search_path='' as $$
declare b bb_inventory_v2.obligation%rowtype;q numeric;v numeric;opened date;
begin
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-obligation:'||p_obligation,0));
 select * into b from bb_inventory_v2.obligation where obligation_id=p_obligation for update;
 if not found or b.kind is distinct from p_kind then raise exception 'Invalid obligation';end if;
 select business_date into opened from bb_inventory_v2.advanced_document where document_id=p_obligation;
 if p_day<opened or p_qty is null or p_qty<=0 or p_qty<>round(p_qty,6) then raise exception 'Invalid settlement date or quantity';end if;
 select coalesce(sum(qty),0),coalesce(sum(basis_usd),0) into q,v from bb_inventory_v2.obligation_settlement where obligation_id=p_obligation;
 if q+p_qty>b.qty then raise exception 'Settlement exceeds remaining obligation';end if;
 return round(b.value_usd*(q+p_qty)/b.qty,6)-v;
end $$;

-- One-for-one replacement even when supplier provides a DIFFERENT SKU.
-- Replacement expiry is actual incoming expiry. Original claim value, not
-- replacement product average, is restored. No income or COGS is created.
create function bb_inventory_v2.receive_claim(p_id text,p_claim text,p_day date,p_actor text,p_code text,p_scope text,p_expiry date,p_qty numeric)
returns numeric language plpgsql security invoker set search_path='' as $$
declare req jsonb:=jsonb_build_array(p_claim,p_actor,p_code,p_scope,p_expiry,p_qty);prev numeric;basis numeric;e bb_inventory_v2.event%rowtype;
begin
 prev:=bb_inventory_v2.advanced_begin(p_id,'CLAIM_RECEIPT',req,p_day);if prev is not null then return prev;end if;
 if p_scope is null or p_scope not like 'W:_%' or p_expiry is null then raise exception 'Replacement requires verified expiry and warehouse';end if;
 basis:=bb_inventory_v2.settlement_basis(p_claim,'EXCHANGE',p_qty,p_day);
 e:=bb_inventory_v2.post(jsonb_build_array('advanced',p_id,1)::text,'CLAIM_RECEIPT',p_code,p_day,p_actor,p_id,p_qty,null,p_scope,null,p_expiry,basis);
 insert into bb_inventory_v2.advanced_document values(p_id,'CLAIM_RECEIPT',req,p_day,basis);
 insert into bb_inventory_v2.obligation_settlement(document_id,obligation_id,qty,basis_usd,actual_usd,event_id) values(p_id,p_claim,p_qty,basis,e.value_usd,e.event_id);
 return basis;
end $$;

-- Return borrowed units from current stock: settle original acquisition basis
-- independently of the returned stock carrying value; difference is explicit.
-- No sale COGS. Do not activate until settlement journal policy is approved.
create function bb_inventory_v2.return_borrow(p_id text,p_borrow text,p_day date,p_actor text,p_scope text,p_expiry date,p_qty numeric)
returns numeric language plpgsql security invoker set search_path='' as $$
declare req jsonb:=jsonb_build_array(p_borrow,p_actor,p_scope,p_expiry,p_qty);prev numeric;basis numeric;code text;e bb_inventory_v2.event%rowtype;
begin
 prev:=bb_inventory_v2.advanced_begin(p_id,'BORROW_RETURN',req,p_day);if prev is not null then return prev;end if;
 if p_scope is null or p_scope not like 'B:_%' then raise exception 'Borrow return requires batch scope';end if;
 basis:=bb_inventory_v2.settlement_basis(p_borrow,'BORROW',p_qty,p_day);
 select product_code into code from bb_inventory_v2.obligation where obligation_id=p_borrow;
 e:=bb_inventory_v2.post(jsonb_build_array('advanced',p_id,1)::text,'BORROW_RETURN',code,p_day,p_actor,p_id,p_qty,p_scope,null,p_expiry);
 insert into bb_inventory_v2.advanced_document values(p_id,'BORROW_RETURN',req,p_day,e.value_usd);
 insert into bb_inventory_v2.obligation_settlement(document_id,obligation_id,qty,basis_usd,actual_usd,event_id) values(p_id,p_borrow,p_qty,basis,e.value_usd,e.event_id);
 return e.value_usd;
end $$;

-- The observed legacy writeoff creates a POSTED noncash expense separately
-- from the physical disposal. Verify the actual accounting and register rows
-- before settling all outstanding allocations of one clearance. Never create
-- another expense here. The trusted caller supplies the exact register ID.
create table bb_inventory_v2.writeoff_link (
 writeoff_id text primary key,
 clearance_transaction_id text not null unique,
 expense_id text unique,
 carrying_usd numeric(24,6) not null check(carrying_usd>=0),
 booked_usd numeric(24,2) not null check(booked_usd=round(carrying_usd,2)),
 rounding_difference numeric(24,6) generated always as (carrying_usd-booked_usd) stored,
 check((booked_usd>0)=(expense_id is not null))
);
alter table bb_inventory_v2.writeoff_link enable row level security;
revoke all on bb_inventory_v2.writeoff_link from public,anon,authenticated;
create trigger writeoff_link_immutable before update or delete on bb_inventory_v2.writeoff_link for each row execute function bb_inventory_v2.protect_event();
create function bb_inventory_v2.verify_writeoff(p_writeoff text,p_day date,p_actor uuid)
returns numeric language plpgsql security invoker set search_path='' as $$
declare req jsonb:=jsonb_build_array(p_actor);prev numeric;claim record; total numeric:=0; qty numeric:=0; basis numeric; doc text;
 w public.stock_damage_inventory_writeoffs%rowtype;e public.expenses%rowtype;
begin
 if p_actor is null or p_actor is distinct from auth.uid() or public.bb_is_active_user() is not true then raise exception 'Invalid writeoff actor';end if;
 prev:=bb_inventory_v2.advanced_begin(p_writeoff,'CLAIM_WRITEOFF',req,p_day);if prev is not null then return prev;end if;
 select * into w from public.stock_damage_inventory_writeoffs where writeoff_id=p_writeoff for update;
 if not found or w.writeoff_date is distinct from p_day or w.status is distinct from 'POSTED' or w.currency is distinct from 'USD' then raise exception 'Missing posted writeoff register';end if;
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-clearance:'||w.clearance_transaction_id,0));
 for claim in select * from bb_inventory_v2.obligation where source_ref=w.clearance_transaction_id and kind='WRITEOFF' order by obligation_id loop
  if claim.product_code is distinct from w.product_code then raise exception 'Writeoff SKU mismatch';end if;
  basis:=bb_inventory_v2.settlement_basis(claim.obligation_id,'WRITEOFF',claim.qty,p_day);
  total:=total+basis;qty:=qty+claim.qty;
 end loop;
 if qty=0 or qty is distinct from w.writeoff_qty or round(total,2) is distinct from w.writeoff_value then raise exception 'Writeoff carrying value or quantity mismatch';end if;
 if round(total,2)>0 then
  select * into e from public.expenses where expense_id=w.expense_id for update;
  if not found or e.reference_no is distinct from p_writeoff or e.category_name_snapshot is distinct from 'Inventory Write-Off'
   or e.status is distinct from 'POSTED' or e.currency is distinct from 'USD' or e.exchange_rate is distinct from 1
   or e.payment_method is not null or e.paid_amount is distinct from 0 or e.balance is distinct from 0
   or e.amount is distinct from round(total,2) or e.amount_usd is distinct from round(total,2)
  then raise exception 'Writeoff expense mismatch';end if;
  if (select count(*) from public.expenses where reference_no=p_writeoff)<>1 then raise exception 'Duplicate writeoff expense';end if;
 elsif w.expense_id is not null or exists(select 1 from public.expenses where reference_no=p_writeoff) then
  raise exception 'Zero value writeoff must not create expense';
 end if;
 insert into bb_inventory_v2.advanced_document values(p_writeoff,'CLAIM_WRITEOFF',req,p_day,total);
 insert into bb_inventory_v2.writeoff_link(writeoff_id,clearance_transaction_id,expense_id,carrying_usd,booked_usd)
 values(p_writeoff,w.clearance_transaction_id,w.expense_id,total,round(total,2));
 for claim in select * from bb_inventory_v2.obligation where source_ref=w.clearance_transaction_id and kind='WRITEOFF' order by obligation_id loop
  -- One child settlement per original allocation; one shared actual expense.
  doc:=jsonb_build_array('writeoff',p_writeoff,claim.obligation_id)::text;
  insert into bb_inventory_v2.advanced_document values(doc,'CLAIM_WRITEOFF',jsonb_build_array(p_writeoff,claim.obligation_id),p_day,claim.value_usd);
  insert into bb_inventory_v2.obligation_settlement(document_id,obligation_id,qty,basis_usd,actual_usd,expense_id)
  values(doc,claim.obligation_id,claim.qty,claim.value_usd,claim.value_usd,w.expense_id);
 end loop;
 return total;
end $$;

create view bb_inventory_v2.open_obligations as
select o.obligation_id,o.kind,o.product_code,o.qty-coalesce(s.qty,0) remaining_qty,
 o.value_usd-coalesce(s.value,0) remaining_value_usd
from bb_inventory_v2.obligation o left join
 (select obligation_id,sum(qty) qty,sum(basis_usd) value from bb_inventory_v2.obligation_settlement group by obligation_id) s using(obligation_id);
revoke all on bb_inventory_v2.open_obligations from public,anon,authenticated;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
