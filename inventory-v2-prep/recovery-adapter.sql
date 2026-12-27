-- Supplier return recovery is a monetary claim, not a sale and not an
-- inventory receipt. Existing accounting payment register remains primary.
begin;
create table bb_inventory_v2.recovery_payment_link (
 payment_id text primary key,
 recovery_item_id bigint not null,
 clearance_transaction text not null,
 payment_date date not null,
 paid_usd numeric(24,2) not null check(paid_usd>0),
 basis_usd numeric(24,6) not null check(basis_usd>=0),
 rounding_difference numeric(24,6) generated always as (paid_usd-basis_usd) stored
);
create table bb_inventory_v2.recovery_payment_part (
 payment_id text not null references bb_inventory_v2.recovery_payment_link,
 obligation_id text not null references bb_inventory_v2.obligation,
 basis_usd numeric(24,6) not null check(basis_usd>0),
 primary key(payment_id,obligation_id)
);
create table bb_inventory_v2.recovery_request (
 request_id text primary key check(btrim(request_id)<>''),
 actor_id uuid not null,
 payload jsonb not null,
 payment_id text not null unique references bb_inventory_v2.recovery_payment_link,
 response jsonb not null
);
alter table bb_inventory_v2.recovery_payment_link enable row level security;
alter table bb_inventory_v2.recovery_payment_part enable row level security;
alter table bb_inventory_v2.recovery_request enable row level security;
revoke all on bb_inventory_v2.recovery_payment_link,bb_inventory_v2.recovery_payment_part,bb_inventory_v2.recovery_request from public,anon,authenticated;
create trigger recovery_payment_immutable before update or delete on bb_inventory_v2.recovery_payment_link for each row execute function bb_inventory_v2.protect_event();
create trigger recovery_payment_part_immutable before update or delete on bb_inventory_v2.recovery_payment_part for each row execute function bb_inventory_v2.protect_event();
create trigger recovery_request_immutable before update or delete on bb_inventory_v2.recovery_request for each row execute function bb_inventory_v2.protect_event();

-- Recovery claims track money, not fractions of physical units. The original
-- disposed qty remains visible until its associated claim value is settled.
create or replace view bb_inventory_v2.open_obligations as
select o.obligation_id,o.kind,o.product_code,
 case when o.kind='RECOVERY' then case when o.value_usd-coalesce(r.value,0)=0 then 0::numeric else o.qty end else o.qty-coalesce(s.qty,0) end remaining_qty,
 case when o.kind='RECOVERY' then o.value_usd-coalesce(r.value,0) else o.value_usd-coalesce(s.value,0) end remaining_value_usd
from bb_inventory_v2.obligation o
left join(select obligation_id,sum(qty) qty,sum(basis_usd) value from bb_inventory_v2.obligation_settlement group by 1) s using(obligation_id)
left join(select obligation_id,sum(basis_usd) value from bb_inventory_v2.recovery_payment_part group by 1) r using(obligation_id);
revoke all on bb_inventory_v2.open_obligations from public,anon,authenticated;

create function bb_inventory_v2.recovery_retry(p_payload jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare actor uuid:=auth.uid();req text:=nullif(btrim(p_payload->>'requestId'),'');old bb_inventory_v2.recovery_request%rowtype;
begin
 if actor is null or public.bb_is_active_user() is not true or public.bb_has_module_access('expenses','edit') is not true then raise exception 'Recovery settlement requires Expenses edit access';end if;
 if req is null then raise exception 'Unified recovery settlement requires request ID';end if;
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-recovery-request:'||req,0));
 select * into old from bb_inventory_v2.recovery_request where request_id=req;
 if found then
  if old.actor_id is distinct from actor or old.payload is distinct from p_payload then raise exception 'Recovery request ID reused';end if;
  return old.response||jsonb_build_object('duplicate',true);
 end if;
 return null;
end $$;

-- Verify the actual legacy append-only monetary payment and updated header,
-- then reduce the exact recovery claim. No cash, bank or income entry is
-- invented here; existing financial reporting must use the original payment.
create function bb_inventory_v2.link_recovery_payment(p_payload jsonb,p_payment text,p_response jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare actor uuid:=auth.uid();cfg bb_inventory_v2.control%rowtype;
 pay public.stock_damage_recovery_payments%rowtype;rec public.stock_damage_recovery_items%rowtype;
 total numeric;original_qty numeric;prior_paid numeric;prior_basis numeric;want numeric;remain numeric;available numeric;take numeric;claim record;
 req text:=nullif(btrim(p_payload->>'requestId'),'');retry jsonb;result jsonb;
begin
 retry:=bb_inventory_v2.recovery_retry(p_payload);if retry is not null then return retry;end if;
 select * into cfg from bb_inventory_v2.control where singleton for share;
 if not cfg.enabled then raise exception 'Inventory V2 not activated';end if;
 select * into pay from public.stock_damage_recovery_payments where recovery_payment_id=p_payment for update;
 if not found or pay.created_by is distinct from actor or pay.payment_date<cfg.cutover or (cfg.locked_through is not null and pay.payment_date<=cfg.locked_through)
 or pay.payment_amount_usd is null or pay.payment_amount_usd<=0 or pay.payment_amount_usd<>round(pay.payment_amount_usd,2)
 or pay.currency not in ('USD','KHR') or pay.exchange_rate is null or pay.exchange_rate<=0
 or round(pay.payment_amount/pay.exchange_rate,2) is distinct from pay.payment_amount_usd
 or (pay.currency='USD' and pay.exchange_rate<>1)
 then raise exception 'Invalid posted recovery payment';end if;
 select * into rec from public.stock_damage_recovery_items where recovery_item_id=pay.recovery_item_id for update;
 if not found or pay.payment_date<rec.clearance_date then raise exception 'Recovery date or item mismatch';end if;
 perform pg_advisory_xact_lock(hashtextextended('bb-inv2-clearance:'||rec.clearance_transaction_id,0));
 select coalesce(sum(o.value_usd),0),coalesce(sum(o.qty),0) into total,original_qty from bb_inventory_v2.obligation o where o.source_ref=rec.clearance_transaction_id and o.kind='RECOVERY' and o.product_code=rec.product_code;
 if total<=0 or original_qty is distinct from rec.recovery_qty or round(total,2) is distinct from rec.recovery_value then raise exception 'Recovery register requires reconciled V2 claim';end if;
 select coalesce(sum(paid_usd),0),coalesce(sum(basis_usd),0) into prior_paid,prior_basis from bb_inventory_v2.recovery_payment_link where recovery_item_id=rec.recovery_item_id;
 if prior_paid+pay.payment_amount_usd>rec.recovery_value or prior_paid+pay.payment_amount_usd is distinct from rec.recovered_amount_usd
 or (select coalesce(sum(payment_amount_usd),0) from public.stock_damage_recovery_payments where recovery_item_id=rec.recovery_item_id) is distinct from rec.recovered_amount_usd
 then raise exception 'Recovery payments or balance mismatch';end if;
 if rec.status is distinct from (case when rec.recovered_amount_usd=rec.recovery_value then 'SETTLED' else 'PARTIAL' end) then raise exception 'Recovery status mismatch';end if;
 want:=round(total*rec.recovered_amount_usd/rec.recovery_value,6)-prior_basis;
 if want<0 then raise exception 'Recovery carrying value mismatch';end if;
 insert into bb_inventory_v2.recovery_payment_link(payment_id,recovery_item_id,clearance_transaction,payment_date,paid_usd,basis_usd)
 values(p_payment,rec.recovery_item_id,rec.clearance_transaction_id,pay.payment_date,pay.payment_amount_usd,want);
 remain:=want;
 for claim in select o.* from bb_inventory_v2.obligation o join bb_inventory_v2.advanced_document d on d.document_id=o.obligation_id
 where o.source_ref=rec.clearance_transaction_id and o.kind='RECOVERY' and o.product_code=rec.product_code order by d.business_date,o.obligation_id
 loop
  exit when remain=0;
  select remaining_value_usd into available from bb_inventory_v2.open_obligations where obligation_id=claim.obligation_id;
  take:=least(remain,available);
  if take<=0 then continue;end if;
  insert into bb_inventory_v2.recovery_payment_part values(p_payment,claim.obligation_id,take);
  remain:=remain-take;
 end loop;
 if remain<>0 then raise exception 'Recovery exceeds remaining exact claim';end if;
 result:=p_response||jsonb_build_object('inventoryCostVersion',2,'carryingValueSettledUsd',want,'carryingValueRemainingUsd',total-prior_basis-want);
 insert into bb_inventory_v2.recovery_request values(req,actor,p_payload,p_payment,result);
 return result;
end $$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
