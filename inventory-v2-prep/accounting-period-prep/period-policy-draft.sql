-- DRAFT FOUNDATION ONLY. NOT in the release manifest. No changes to V1/V2.
-- No public API grants. Keep ready=false until every writer and reconciliation
-- path is integrated and tested; do not install this as a stand-alone upgrade.
begin;
create schema bb_accounting_period;
revoke all on schema bb_accounting_period from public, anon, authenticated;
create table bb_accounting_period.control (
 singleton boolean primary key default true check(singleton),
 ready boolean not null default false,
 managed_from date not null check(isfinite(managed_from) and extract(day from managed_from)=1),
 closed_through date not null check(isfinite(closed_through)),
 revision bigint not null default 0 check(revision>=0),
 ledger_revision bigint not null default 0 check(ledger_revision>=0),
 check(closed_through>=managed_from-1 and extract(day from closed_through+1)=1)
);
-- Initial managed month must be chosen by Admin at final integration, not seeded
-- by this draft. Missing control row blocks calls. Dates below managed_from
-- need a reviewed historical correction route, never an implicit permission.
create table bb_accounting_period.history (
 revision bigint primary key,
 request_id text not null unique check(nullif(btrim(request_id),'') is not null),
 actor_id uuid not null,
 action text not null check(action in ('CLOSE','REOPEN')),
 period_start date not null check(isfinite(period_start) and extract(day from period_start)=1),
 previous_locked_through date not null,
 revised_locked_through date not null,
 reason text not null check(length(btrim(reason)) between 1 and 500),
 evidence_ref text,
 created_at timestamptz not null default clock_timestamp()
);
alter table bb_accounting_period.control enable row level security;
alter table bb_accounting_period.history enable row level security;
revoke all on all tables in schema bb_accounting_period from public, anon, authenticated;

-- Internal policy guard. All economic paths must acquire this shared lock
-- BEFORE taking individual document or SKU locks; transitions acquire it
-- exclusively. One order, including offline/scheduled/service writers.
create function bb_accounting_period.assert_open(p_business_date date)
returns void language plpgsql security invoker set search_path='' as $$
declare c bb_accounting_period.control%rowtype;
begin
 if p_business_date is null or not isfinite(p_business_date) then
   raise exception 'Actual accounting date required';
 end if;
 perform pg_advisory_xact_lock_shared(hashtextextended('bb-accounting-period-global',0));
 select * into strict c from bb_accounting_period.control where singleton;
 if not c.ready then raise exception 'Accounting period policy not integrated';end if;
 if p_business_date<c.managed_from or p_business_date<=c.closed_through then
   raise exception 'Accounting period closed or outside managed history';
 end if;
end $$;

-- Internal permission-checked reopening. The separate period-api-candidate
-- close route requires private server reconciliation proof at the latest ledger
-- revision. Never accept a client flag or arbitrary evidence reference.
create function bb_accounting_period.reopen_draft(
 p_month date,p_expected_revision bigint,p_request_id text,p_reason text
) returns bigint language plpgsql security invoker set search_path='' as $$
declare c bb_accounting_period.control%rowtype; h bb_accounting_period.history%rowtype; actor uuid:=auth.uid();
begin
 if actor is null or public.bb_is_active_user() is not true or public.bb_is_admin() is not true then
   raise exception 'Active admin required';
 end if;
 if p_month is null or not isfinite(p_month) or extract(day from p_month)<>1
  or nullif(btrim(p_request_id),'') is null or length(p_request_id)>160
  or nullif(btrim(p_reason),'') is null or length(btrim(p_reason))>500 then
   raise exception 'Month, request and reason required';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('bb-accounting-period-global',0));
 select * into strict c from bb_accounting_period.control where singleton for update;
 if not c.ready then raise exception 'Accounting period policy not integrated';end if;
 select * into h from bb_accounting_period.history where request_id=p_request_id;
 if found then
   if h.actor_id<>actor or h.action<>'REOPEN' or h.period_start<>p_month or h.reason<>btrim(p_reason) then
     raise exception 'Conflicting accounting period request';
   end if;
   return h.revision;
 end if;
 if p_expected_revision is distinct from c.revision then raise exception 'Period changed; refresh';end if;
 if p_month<c.managed_from or p_month>c.closed_through then raise exception 'Select a closed managed period';end if;
 -- Reopen chosen and every later period via one contiguous boundary.
 update bb_accounting_period.control set closed_through=p_month-1,revision=c.revision+1,ledger_revision=c.ledger_revision+1 where singleton;
 insert into bb_accounting_period.history(revision,request_id,actor_id,action,period_start,previous_locked_through,revised_locked_through,reason)
 values(c.revision+1,p_request_id,actor,'REOPEN',p_month,c.closed_through,p_month-1,btrim(p_reason));
 return c.revision+1;
end $$;
create function bb_accounting_period.prevent_history_mutation()
returns trigger language plpgsql security invoker set search_path='' as $$
begin raise exception 'Accounting period transition history is immutable';end $$;
create trigger period_history_immutable before update or delete on bb_accounting_period.history
 for each row execute function bb_accounting_period.prevent_history_mutation();
create trigger period_history_no_truncate before truncate on bb_accounting_period.history
 for each statement execute function bb_accounting_period.prevent_history_mutation();
revoke execute on all functions in schema bb_accounting_period from public,anon,authenticated;
commit;
