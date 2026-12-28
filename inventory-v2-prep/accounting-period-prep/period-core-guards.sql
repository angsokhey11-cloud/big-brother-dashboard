-- Core database writer coverage candidate. Requires period-policy-draft.sql
-- and period-api-candidate.sql. Never enable ready until the remaining routes,
-- financial status updates, derived ledgers and V2 replay are verified.
-- The date guard sees both OLD and NEW dates; deleting or moving a posted
-- document out of a closed period is not a bypass. Current-date payment and
-- return transactions are checked on their own business dates.
create function bb_accounting_period.guard_write_statement()
returns trigger language plpgsql security definer set search_path='' as $$
declare enabled boolean;
begin
 select ready into enabled from bb_accounting_period.control where singleton;
 if enabled is not true then return null;end if;
 -- Exclusive writer lock before rows are mutated; close/reopen uses same key.
 -- Called once per SQL statement. Conservative proof invalidation, even if a
 -- statement ultimately touches no rows. Rolls back with the accounting write.
 perform pg_advisory_xact_lock(hashtextextended('bb-accounting-period-global',0));
 perform bb_accounting_period.touch_ledger();
 return null;
end $$;

create function bb_accounting_period.guard_business_dates()
returns trigger language plpgsql security definer set search_path='' as $$
declare enabled boolean; old_row jsonb; new_row jsonb; old_date date; new_date date; date_key text:=tg_argv[0];
 ignore_cols text[]; time_kind text:=tg_argv[1];
begin
 select ready into enabled from bb_accounting_period.control where singleton;
 if enabled is not true then if tg_op='DELETE' then return old;else return new;end if;end if;
 -- Existing authorized payment/return writers may update derived balances of
 -- historical headers. The actual dated payment/return row has its own guard.
 -- Do not ignore source status for generic cancellation/financial edits. These
 -- derived-field exceptions need end-to-end existing-RPC regression coverage.
 if tg_op='UPDATE' then
  old_row:=to_jsonb(old);new_row:=to_jsonb(new);
  ignore_cols:=case tg_table_name
   when 'invoices' then array['amount_paid','outstanding','reversal_amount','status','updated_at']
   when 'purchases' then array['amount_paid','payable','payment_status','due_usd','due_khr','updated_at']
   when 'expenses' then array['paid_amount','balance','status','updated_at']
   else array['updated_at'] end;
  if (old_row-ignore_cols)=(new_row-ignore_cols)
   and (tg_table_name<>'invoices' or upper(coalesce(new_row->>'status','')) in ('PAID','UNPAID','PROCESSING','REVERSED','PARTIAL','PARTIALLY PAID'))
   and (tg_table_name<>'expenses' or upper(coalesce(new_row->>'status','')) in ('PAID','POSTED','PARTIAL','PARTIALLY PAID','UNPAID'))
   then return new;end if;
 end if;
 if tg_op<>'INSERT' then
  old_row:=to_jsonb(old);
  old_date:=case when time_kind='timestamp' then ((old_row->>date_key)::timestamptz at time zone 'Asia/Phnom_Penh')::date else (old_row->>date_key)::date end;
  perform bb_accounting_period.assert_open(old_date);
 end if;
 if tg_op<>'DELETE' then
  new_row:=to_jsonb(new);
  new_date:=case when time_kind='timestamp' then ((new_row->>date_key)::timestamptz at time zone 'Asia/Phnom_Penh')::date else (new_row->>date_key)::date end;
  perform bb_accounting_period.assert_open(new_date);
 end if;
 if tg_op='DELETE' then return old;else return new;end if;
end $$;

-- Guard document detail edits through their parent business dates, not the
-- detail's creation timestamp. Immutable header ID and old/new parent checks.
create function bb_accounting_period.guard_detail_dates()
returns trigger language plpgsql security definer set search_path='' as $$
declare enabled boolean; id_old text;id_new text; day date;tbl text:=tg_argv[0];i text:=tg_argv[1]; date_col text:=tg_argv[2];
begin
 select ready into enabled from bb_accounting_period.control where singleton;
 if enabled is not true then if tg_op='DELETE' then return old;else return new;end if;end if;
 if not ((tbl='invoices' and i='invoice_id' and date_col='invoice_date') or (tbl='purchases' and i='purchase_id' and date_col='purchase_date')
 or (tbl='payments' and i='payment_id' and date_col='payment_date')) then raise exception 'Unverified detail-date route';end if;
 if tg_op<>'INSERT' then id_old:=to_jsonb(old)->>i;end if;
 if tg_op<>'DELETE' then id_new:=to_jsonb(new)->>i;end if;
 if tg_op<>'INSERT' then
  execute format('select %I from public.%I where %I=$1',date_col,tbl,i) into day using id_old;
  perform bb_accounting_period.assert_open(day);
 end if;
 if tg_op<>'DELETE' then
  execute format('select %I from public.%I where %I=$1',date_col,tbl,i) into day using id_new;
  perform bb_accounting_period.assert_open(day);
 end if;
 if tg_op='DELETE' then return old;else return new;end if;
end $$;
create function bb_accounting_period.guard_truncate() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if (select ready from bb_accounting_period.control where singleton) is true then raise exception 'Accounting records cannot be truncated';end if;
 return null;
end $$;
do $attach$
declare a record;
begin
 for a in select * from (values
   ('invoices','invoice_date','date'),('payments','payment_date','date'),('sales_returns','return_date','date'),
   ('purchases','purchase_date','date'),('purchase_payments','payment_date','date'),('expenses','expense_date','date'),
   ('expense_payments','payment_date','date'),('expense_payment_batches','payment_date','date'),
   ('stock_activity','activity_date','date'),('bb_invoice_direct_refunds','refund_date','date'),
   ('daily_receivable_cash_collections','receive_date','date'),('daily_cash_ledger','entry_at','timestamp'),
   ('cash_vault_ledger','entry_at','timestamp'),('daily_cash_transfers','transfer_at','timestamp'),
   ('bb_bank_refund_ledger','entry_at','timestamp'),('vault_exchange_realizations','realized_at','timestamp'),
   ('stock_customer_borrow_clearances','clear_date','date'),('stock_damage_inventory_writeoffs','writeoff_date','date'),
   ('stock_damage_recovery_payments','payment_date','date')
 ) t(tbl,dc,kind) loop
  if not exists(select from information_schema.columns where table_schema='public' and table_name=a.tbl and column_name=a.dc
     and (a.kind='date' and data_type='date' or a.kind='timestamp' and data_type='timestamp with time zone'))
   then raise exception 'Accounting guard schema changed: %.%',a.tbl,a.dc;end if;
  execute format('create trigger bb_period_statement before insert or update or delete on public.%I for each statement execute function bb_accounting_period.guard_write_statement()',a.tbl);
  execute format('create trigger bb_period_date before insert or update or delete on public.%I for each row execute function bb_accounting_period.guard_business_dates(%L,%L)',a.tbl,a.dc,a.kind);
  execute format('create trigger bb_period_truncate before truncate on public.%I for each statement execute function bb_accounting_period.guard_truncate()',a.tbl);
 end loop;
 for a in select * from (values
   ('invoice_lines','invoices','invoice_id','invoice_date'),
   ('purchase_items','purchases','purchase_id','purchase_date'),
   ('payment_allocations','payments','payment_id','payment_date')
 ) t(tbl,parent,id,dc) loop
  execute format('create trigger bb_period_statement before insert or update or delete on public.%I for each statement execute function bb_accounting_period.guard_write_statement()',a.tbl);
  execute format('create trigger bb_period_date before insert or update or delete on public.%I for each row execute function bb_accounting_period.guard_detail_dates(%L,%L,%L)',a.tbl,a.parent,a.id,a.dc);
  execute format('create trigger bb_period_truncate before truncate on public.%I for each statement execute function bb_accounting_period.guard_truncate()',a.tbl);
 end loop;
end $attach$;
revoke execute on all functions in schema bb_accounting_period from public,anon,authenticated;
