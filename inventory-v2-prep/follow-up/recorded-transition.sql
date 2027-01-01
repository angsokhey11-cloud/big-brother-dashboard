-- Rehearsal candidate: adopt the current register without replaying legacy
-- same-month movements. No activation procedure is supplied by this file.
begin;
create table bb_inventory_v2.transition_capture(
 snapshot_ref text primary key, month_start date not null check(extract(day from month_start)=1),
 captured_at timestamptz not null default clock_timestamp(),
 row_count bigint not null check(row_count>=0), fingerprint text not null check(fingerprint ~ '^[0-9a-f]{64}$')
);
create table bb_inventory_v2.transition_legacy_row(
 snapshot_ref text not null references bb_inventory_v2.transition_capture,
 transaction_id text not null, row_data jsonb not null,
 primary key(snapshot_ref,transaction_id)
);
alter table bb_inventory_v2.transition_capture enable row level security;
alter table bb_inventory_v2.transition_legacy_row enable row level security;
revoke all on bb_inventory_v2.transition_capture,bb_inventory_v2.transition_legacy_row from public,anon,authenticated;
create trigger transition_capture_immutable before update or delete on bb_inventory_v2.transition_capture for each row execute function bb_inventory_v2.protect_event();
create trigger transition_row_immutable before update or delete on bb_inventory_v2.transition_legacy_row for each row execute function bb_inventory_v2.protect_event();

-- Explicitly support only the observed stock paths. Other legacy postings
-- require reviewed COGS/settlement attribution before this transition.
create function bb_inventory_v2.transition_preview(p_month date)
returns table(row_count bigint,fingerprint text,unsupported_rows bigint)
language sql stable security invoker set search_path='' as $$
 select count(*),encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(a) order by to_jsonb(a)::text)::text,'[]'),'UTF8')),'hex'),
 count(*) filter(where not coalesce(
  a.transaction_id is not null and a.qty>0 and a.line_value>=0 and a.product_code is not null and (
   (a.movement_type='BACK_SALE' and (a.from_bucket,a.to_bucket) in (('BATCH_PENDING','WAREHOUSE_GOOD'),('BATCH_ZERO_COST','WAREHOUSE_ZERO_COST')))
   or (a.movement_type='STOCK_DAMAGE' and a.from_bucket in ('BATCH_PENDING','BATCH_ZERO_COST','WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST') and a.to_bucket='DAMAGED')
   or (a.movement_type='DAMAGE_CLEAR' and a.from_bucket='DAMAGED' and a.to_bucket='CLEARED' and a.damage_clearance_type in ('EXCHANGE_FOR_GOOD_PRODUCTS','DEDUCT_AS_COST'))
   or (a.movement_type='DAMAGE_EXCHANGE_RECEIVE' and a.from_bucket='EXCHANGE_PENDING' and a.to_bucket='WAREHOUSE_GOOD')
   or (a.movement_type='RECEIVE_FROM_CLIENT' and a.from_bucket='EXTERNAL' and a.to_bucket='WAREHOUSE_ZERO_COST' and a.line_value=0)
  ),false))
 from public.stock_activity a where a.activity_date>=p_month
$$;

create function bb_inventory_v2.capture_transition(p_month date,p_snapshot text,p_fingerprint text)
returns bigint language plpgsql security invoker set search_path='' as $$
declare p record; n bigint;
begin
 if p_month is null or not isfinite(p_month) or extract(day from p_month)<>1 or nullif(btrim(p_snapshot),'') is null then raise exception 'Invalid transition boundary';end if;
 perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
 lock table public.stock_activity in share mode;
 lock table bb_inventory_v2.control in access exclusive mode;
 if not exists(select from bb_inventory_v2.control where singleton and not enabled and snapshot_ref is null)
 or exists(select from bb_inventory_v2.event) or exists(select from bb_inventory_v2.pool)
 or exists(select from bb_inventory_v2.transition_capture) then raise exception 'Requires disabled unseeded transition';end if;
 select * into strict p from bb_inventory_v2.transition_preview(p_month);
 if p.fingerprint is distinct from p_fingerprint or p.unsupported_rows<>0 then raise exception 'Transition changed or contains unsupported rows';end if;
 insert into bb_inventory_v2.transition_capture(snapshot_ref,month_start,row_count,fingerprint) values(p_snapshot,p_month,p.row_count,p.fingerprint);
 insert into bb_inventory_v2.transition_legacy_row
 select p_snapshot,a.transaction_id,to_jsonb(a) from public.stock_activity a where a.activity_date>=p_month;
 get diagnostics n=row_count;
 if n<>p.row_count then raise exception 'Transition archive row count mismatch';end if;
 return n;
end $$;

create function bb_inventory_v2.transition_matches(p_month date,p_snapshot text)
returns boolean language sql stable security invoker set search_path='' as $$
 select exists(select from bb_inventory_v2.transition_capture c cross join bb_inventory_v2.transition_preview(p_month) p
  where c.snapshot_ref=p_snapshot and c.month_start=p_month and c.fingerprint=p.fingerprint and c.row_count=p.row_count and p.unsupported_rows=0
  and c.row_count=(select count(*) from bb_inventory_v2.transition_legacy_row r where r.snapshot_ref=p_snapshot))
 and not exists(select from public.stock_activity a where a.activity_date>=p_month and not exists(
  select from bb_inventory_v2.transition_legacy_row r where r.snapshot_ref=p_snapshot and r.transaction_id=a.transaction_id and r.row_data=to_jsonb(a)))
$$;
create function bb_inventory_v2.transition_contains(p_snapshot text,p_transaction text,p_day date)
returns boolean language sql stable security invoker set search_path='' as $$
 select exists(select from bb_inventory_v2.transition_legacy_row r where r.snapshot_ref=p_snapshot and r.transaction_id=p_transaction and (r.row_data->>'activity_date')::date=p_day)
$$;

-- Delta to reverse archived, already-booked movement, by good/damaged stock.
-- The USD columns are the legacy recorded line amounts, not an invented
-- retrospective moving-average valuation or a new expense/COGS entry.
create function bb_inventory_v2.transition_opening_delta(p_snapshot text,p_month date)
returns table(product_code text,warehouse_qty numeric,batch_qty numeric,damage_qty numeric,good_value_usd numeric,damage_value_usd numeric)
language sql stable security invoker set search_path='' as $$
 with rows as (
  select r.row_data j from bb_inventory_v2.transition_legacy_row r
  where r.snapshot_ref=p_snapshot and (r.row_data->>'activity_date')::date>=p_month
 ), signed as (
  select j->>'product_code' code,j->>'from_bucket' bucket,(j->>'qty')::numeric qty,(j->>'line_value')::numeric val from rows
  union all
  select j->>'product_code',j->>'to_bucket',-(j->>'qty')::numeric,-(j->>'line_value')::numeric from rows
 )
 select code,
 coalesce(sum(qty) filter(where bucket in ('WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST')),0),
 coalesce(sum(qty) filter(where bucket in ('BATCH_PENDING','BATCH_ZERO_COST')),0),
 coalesce(sum(qty) filter(where bucket='DAMAGED'),0),
 coalesce(sum(val) filter(where bucket in ('WAREHOUSE_GOOD','WAREHOUSE_ZERO_COST','BATCH_PENDING','BATCH_ZERO_COST')),0),
 coalesce(sum(val) filter(where bucket='DAMAGED'),0)
 from signed group by code
$$;

-- Preserve the strict existing seed validation. Permit only the exact
-- immutable, freshly reverified archive for same-month existing postings.
do $patch$
declare d text:=pg_get_functiondef('bb_inventory_v2.seed_approved_opening(date,text,jsonb,jsonb,jsonb,jsonb,jsonb,jsonb,text)'::regprocedure);
 old text; replacement text;
begin
 old:='if exists(select 1 from public.stock_activity where activity_date>=p_cutover) then raise exception ''Legacy stock posting on or after cutoff; refresh opening snapshot'';end if;';
 replacement:='if exists(select 1 from public.stock_activity where activity_date>=p_cutover) or exists(select 1 from bb_inventory_v2.transition_capture) then if not bb_inventory_v2.transition_matches(p_cutover,p_snapshot) then raise exception ''Legacy stock posting on or after cutoff; missing or stale transition archive'';end if;end if;';
 if strpos(d,old)=0 then raise exception 'Opening seed guard changed';end if;
 d:=replace(d,old,replacement);
 old:='if day is null or day>=p_cutover or booked is null';
 replacement:='if day is null or (day>=p_cutover and not bb_inventory_v2.transition_contains(p_snapshot,x.source_ref,day)) or booked is null';
 if strpos(d,old)=0 then raise exception 'Obligation source date guard changed';end if;
 d:=replace(d,old,replacement);
 old:='and to_bucket=''DAMAGED'' and activity_date<p_cutover;';
 replacement:='and to_bucket=''DAMAGED'' and (activity_date<p_cutover or bb_inventory_v2.transition_contains(p_snapshot,transaction_id,activity_date));';
 if strpos(d,old)=0 then raise exception 'Damage source date guard changed';end if;
 d:=replace(d,old,replacement);
 execute d;
end $patch$;

-- Keep the canonical algorithm intact, adding only the captured legacy
-- delta. The exact row set is disjoint from future canonical postings.
do $patch$
declare d text:=pg_get_functiondef('bb_inventory_v2.month_beginning_stock(date)'::regprocedure);
 old text; replacement text;
begin
 old:='), scope_balance as (';
 replacement:='
  union all select t.product_code,''W:TRANSITION'',t.warehouse_qty from bb_inventory_v2.transition_opening_delta(cfg.snapshot_ref,p_month) t
  union all select t.product_code,''B:TRANSITION'',t.batch_qty from bb_inventory_v2.transition_opening_delta(cfg.snapshot_ref,p_month) t
  union all select t.product_code,''D:TRANSITION'',t.damage_qty from bb_inventory_v2.transition_opening_delta(cfg.snapshot_ref,p_month) t
 ), scope_balance as (';
 if strpos(d,old)=0 then raise exception 'Month opening quantity anchor changed';end if;
 d:=replace(d,old,replacement);
 old:='), pool_balance as (';
 replacement:='
  union all select t.product_code,''GOOD'',t.good_value_usd from bb_inventory_v2.transition_opening_delta(cfg.snapshot_ref,p_month) t
  union all select t.product_code,''D:TRANSITION'',t.damage_value_usd from bb_inventory_v2.transition_opening_delta(cfg.snapshot_ref,p_month) t
 ), pool_balance as (';
 if strpos(d,old)=0 then raise exception 'Month opening value anchor changed';end if;
 execute replace(d,old,replacement);
end $patch$;
revoke execute on all functions in schema bb_inventory_v2 from public,anon,authenticated;
commit;
