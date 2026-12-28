-- Candidate API for actual Admin Work screen. Depends on private draft policy.
-- Intentionally no ready/verification seeding and no production rollout.
-- Trusted reconciliation must produce a proof under the exclusive period
-- writer lock. Client cannot insert a proof or turn the policy on.
create table bb_accounting_period.close_evidence(
 period_start date not null check(isfinite(period_start) and extract(day from period_start)=1),
 ledger_revision bigint not null check(ledger_revision>=0),
 fingerprint text not null check(fingerprint ~ '^[a-f0-9]{64}$'),
 proof_ref text not null check(nullif(btrim(proof_ref),'') is not null),
 verified_at timestamptz not null default clock_timestamp(),
 primary key(period_start,ledger_revision)
);
alter table bb_accounting_period.close_evidence enable row level security;
revoke all on bb_accounting_period.close_evidence from public,anon,authenticated;
create trigger close_proof_immutable before update or delete on bb_accounting_period.close_evidence
 for each row execute function bb_accounting_period.prevent_history_mutation();
create trigger close_proof_no_truncate before truncate on bb_accounting_period.close_evidence
 for each statement execute function bb_accounting_period.prevent_history_mutation();

-- Server-side mechanism for a trusted reconciliation/posting integration to
-- invalidate old close evidence. Called while the posting transaction owns
-- the shared period lock. Do not grant this to user-facing roles.
create function bb_accounting_period.touch_ledger() returns bigint
language plpgsql security invoker set search_path='' as $$
declare r bigint;
begin
 perform pg_advisory_xact_lock_shared(hashtextextended('bb-accounting-period-global',0));
 update bb_accounting_period.control set ledger_revision=ledger_revision+1 where singleton and ready returning ledger_revision into r;
 if not found then raise exception 'Accounting period policy not integrated';end if;
 return r;
end $$;

create function bb_accounting_period.close_checked(
 p_month date,p_expected_revision bigint,p_request_id text,p_reason text
) returns bigint language plpgsql security invoker set search_path='' as $$
declare c bb_accounting_period.control%rowtype; h bb_accounting_period.history%rowtype;
 e bb_accounting_period.close_evidence%rowtype; actor uuid:=auth.uid();
 last_day date; today date:=(clock_timestamp() at time zone 'Asia/Phnom_Penh')::date;
begin
 if actor is null or public.bb_is_active_user() is not true or public.bb_is_admin() is not true then raise exception 'Active admin required';end if;
 if p_month is null or not isfinite(p_month) or extract(day from p_month)<>1
 or nullif(btrim(p_request_id),'') is null or length(p_request_id)>160
 or nullif(btrim(p_reason),'') is null or length(btrim(p_reason))>500 then raise exception 'Month, request and reason required';end if;
 perform pg_advisory_xact_lock(hashtextextended('bb-accounting-period-global',0));
 select * into strict c from bb_accounting_period.control where singleton for update;
 if not c.ready then raise exception 'Accounting period policy not integrated';end if;
 select * into h from bb_accounting_period.history where request_id=p_request_id;
 if found then
  if h.actor_id<>actor or h.action<>'CLOSE' or h.period_start<>p_month or h.reason<>btrim(p_reason)
   then raise exception 'Conflicting accounting period request';end if;
  return h.revision;
 end if;
 if p_expected_revision is distinct from c.revision then raise exception 'Period changed; refresh';end if;
 last_day:=(p_month+interval '1 month')::date-1;
 if p_month<>c.closed_through+1 or p_month<c.managed_from or last_day>=today then raise exception 'Close completed periods sequentially';end if;
 select * into e from bb_accounting_period.close_evidence where period_start=p_month and ledger_revision=c.ledger_revision;
 if not found then raise exception 'Fresh server-side reconciliation required before closing';end if;
 update bb_accounting_period.control set closed_through=last_day,revision=c.revision+1 where singleton;
 insert into bb_accounting_period.history(revision,request_id,actor_id,action,period_start,previous_locked_through,revised_locked_through,reason,evidence_ref)
 values(c.revision+1,p_request_id,actor,'CLOSE',p_month,c.closed_through,last_day,btrim(p_reason),e.proof_ref);
 return c.revision+1;
end $$;
revoke execute on all functions in schema bb_accounting_period from public,anon,authenticated;

-- Narrow API wrapper. Server owns authorization and the eligibility decision.
-- No public direct access to private tables or internal replay functions.
create function public.bb_accounting_periods_v1(p_year integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c bb_accounting_period.control%rowtype; today date:=(clock_timestamp() at time zone 'Asia/Phnom_Penh')::date;
 y integer:=coalesce(p_year,extract(year from today)::int); result jsonb;
begin
 if auth.uid() is null or public.bb_is_active_user() is not true or public.bb_is_admin() is not true then raise exception 'Active admin required';end if;
 if y<2000 or y>extract(year from today)::int+1 then raise exception 'Invalid calendar year';end if;
 select * into c from bb_accounting_period.control where singleton;
 if not found then return jsonb_build_object('ready',false,'reason','Accounting period management not initialized','year',y,'periods','[]'::jsonb,'history','[]'::jsonb);end if;
 select coalesce(jsonb_agg(jsonb_build_object('start',d::date,'end',(d+interval '1 month')::date-1,
  'status',case when d::date<c.managed_from then 'UNMANAGED' when d::date>today then 'FUTURE' when d::date<=c.closed_through then 'CLOSED' else 'OPEN' end,
  'canReopen',c.ready and d::date>=c.managed_from and d::date<=c.closed_through,
  'canClose',c.ready and d::date=c.closed_through+1 and (d+interval '1 month')::date<=today
   and exists(select from bb_accounting_period.close_evidence e where e.period_start=d::date and e.ledger_revision=c.ledger_revision),
  'needsReconciliation',c.ready and d::date=c.closed_through+1 and (d+interval '1 month')::date<=today
   and not exists(select from bb_accounting_period.close_evidence e where e.period_start=d::date and e.ledger_revision=c.ledger_revision)) order by d),'[]'::jsonb)
 into result from generate_series(make_date(y,1,1)::timestamp,make_date(y,12,1)::timestamp,interval '1 month') d;
 return jsonb_build_object('ready',c.ready,'year',y,'today',today,'revision',c.revision,'periods',result,'managedFrom',c.managed_from,
  'closedThrough',c.closed_through,'reason',case when not c.ready then 'Reconciliation integration not ready' end,
  'history',coalesce((select jsonb_agg(to_jsonb(v) order by v.revision desc) from (
    select h.revision,h.actor_id,coalesce(s.staff_name,u.email,'Admin') actor_name,h.action,h.period_start,h.previous_locked_through,h.revised_locked_through,h.reason,h.evidence_ref,h.created_at
    from bb_accounting_period.history h left join public.app_users u on u.user_id=h.actor_id left join public.staff s on s.staff_id=u.staff_id
    where extract(year from h.period_start)=y order by h.revision desc limit 100
  ) v),'[]'::jsonb));
end $$;
create function public.bb_accounting_period_transition_v1(p_action text,p_month date,p_revision bigint,p_request_id text,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r bigint;
begin
 if auth.uid() is null or public.bb_is_active_user() is not true or public.bb_is_admin() is not true then raise exception 'Active admin required';end if;
 if p_action='CLOSE' then
  r:=bb_accounting_period.close_checked(p_month,p_revision,p_request_id,p_reason);
 elsif p_action='REOPEN' then
  r:=bb_accounting_period.reopen_draft(p_month,p_revision,p_request_id,p_reason);
 else raise exception 'Invalid accounting period action';end if;
 return jsonb_build_object('success',true,'revision',r);
end $$;
revoke execute on function public.bb_accounting_periods_v1(integer),public.bb_accounting_period_transition_v1(text,date,bigint,text,text) from public,anon;
grant execute on function public.bb_accounting_periods_v1(integer),public.bb_accounting_period_transition_v1(text,date,bigint,text,text) to authenticated;
