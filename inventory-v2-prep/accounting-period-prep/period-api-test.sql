-- Synthetic empty rehearsal, one transaction incl. DDL; end with rollback.
do $$begin
 if exists(select from auth.users) or exists(select from public.app_users) or exists(select from public.stock_activity)
 or exists(select from public.invoices) or exists(select from bb_inventory_v2.event)
 then raise exception 'Requires empty isolated rehearsal';end if;
end $$;
insert into public.app_user_allowlist(email,role) values('period-test-admin@example.invalid','admin'),('period-test-staff@example.invalid','editor');
insert into auth.users(id,email) values('00000000-0000-4000-8000-000000000041','period-test-admin@example.invalid'),('00000000-0000-4000-8000-000000000042','period-test-staff@example.invalid');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000041',true);
do $test$
declare m date:=date_trunc('month',now() at time zone 'Asia/Phnom_Penh')::date-interval '2 months';
 next_month date:=(m+interval '1 month')::date; r jsonb; rev bigint;
begin
 if public.bb_is_admin() is not true or public.bb_is_active_user() is not true then raise exception 'Admin fixture not authorized';end if;
 r:=public.bb_accounting_periods_v1(extract(year from m)::int);
 if r->>'ready'<>'false' then raise exception 'Uninitialized policy was exposed as ready';end if;
 insert into bb_accounting_period.control(managed_from,closed_through) values(m,m-1);
 begin
  perform public.bb_accounting_period_transition_v1('CLOSE',m,0,'closed-test','reason');
  raise exception 'MISSED disabled policy';
 exception when others then if sqlerrm not like 'Accounting period policy not integrated%' then raise;end if;end;
 -- TEST ONLY: integration flag and synthetic proof are owner-controlled.
 update bb_accounting_period.control set ready=true;
 begin
  perform public.bb_accounting_period_transition_v1('CLOSE',m,0,'closed-test','reason');
  raise exception 'MISSED missing reconciliation';
 exception when others then if sqlerrm not like 'Fresh server-side reconciliation required%' then raise;end if;end;
 insert into bb_accounting_period.close_evidence(period_start,ledger_revision,fingerprint,proof_ref) values(m,0,repeat('a',64),'synthetic-close-proof');
 perform bb_accounting_period.touch_ledger();
 begin
  perform public.bb_accounting_period_transition_v1('CLOSE',m,0,'closed-test','reason');
  raise exception 'MISSED stale reconciliation';
 exception when others then if sqlerrm not like 'Fresh server-side reconciliation required%' then raise;end if;end;
 insert into bb_accounting_period.close_evidence(period_start,ledger_revision,fingerprint,proof_ref) values(m,1,repeat('b',64),'synthetic-fresh-proof'),(next_month,1,repeat('c',64),'synthetic-next-proof');
 r:=public.bb_accounting_period_transition_v1('CLOSE',m,0,'closed-test','reason');
 if (r->>'revision')::bigint<>1 then raise exception 'Close revision mismatch';end if;
 r:=public.bb_accounting_period_transition_v1('CLOSE',m,0,'closed-test','reason');
 if (r->>'revision')::bigint<>1 then raise exception 'Idempotency mismatch';end if;
 begin
  perform bb_accounting_period.assert_open(m);
  raise exception 'MISSED closed date';
 exception when others then if sqlerrm not like 'Accounting period closed%' then raise;end if;end;
 perform bb_accounting_period.assert_open(next_month);
 begin
  perform public.bb_accounting_period_transition_v1('CLOSE',next_month,0,'stale-revision','reason');
  raise exception 'MISSED stale period revision';
 exception when others then if sqlerrm not like 'Period changed; refresh%' then raise;end if;end;
 r:=public.bb_accounting_period_transition_v1('CLOSE',next_month,1,'closed-next','reason');
 if (r->>'revision')::bigint<>2 then raise exception 'Second close revision mismatch';end if;
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000042',true);
 begin
  perform public.bb_accounting_periods_v1(extract(year from m)::int);
  raise exception 'MISSED staff read';
 exception when others then if sqlerrm not like 'Active admin required%' then raise;end if;end;
 begin
  perform public.bb_accounting_period_transition_v1('REOPEN',m,2,'reopen-test','late invoice');
  raise exception 'MISSED staff transition';
 exception when others then if sqlerrm not like 'Active admin required%' then raise;end if;end;
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000041',true);
 r:=public.bb_accounting_period_transition_v1('REOPEN',m,2,'reopen-test','late invoice');
 if (r->>'revision')::bigint<>3 then raise exception 'Reopen revision mismatch';end if;
 perform bb_accounting_period.assert_open(m);
 perform bb_accounting_period.assert_open(next_month);
 if (select count(*) from bb_accounting_period.history)<>3 then raise exception 'Audit history mismatch';end if;
 begin
  perform public.bb_accounting_period_transition_v1('CLOSE',m,3,'close-again','reason');
  raise exception 'MISSED reopen proof invalidation';
 exception when others then if sqlerrm not like 'Fresh server-side reconciliation required%' then raise;end if;end;
 if has_function_privilege('anon','public.bb_accounting_periods_v1(integer)','execute')
  or has_table_privilege('authenticated','bb_accounting_period.close_evidence','insert')
  or has_function_privilege('authenticated','bb_accounting_period.touch_ledger()','execute')
 then raise exception 'Private evidence is exposed';end if;
end $test$;
select 'PASS: Admin-only period API, freshness, idempotency, audit and cascade' result;
