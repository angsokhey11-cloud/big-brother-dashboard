-- Empty rehearsal only, with candidate DDL in same rollback transaction.
-- Test actual business-date guards, not a mock table.
do $$begin
 if exists(select from auth.users) or exists(select from public.stock_activity) or exists(select from public.invoices)
 then raise exception 'Requires empty isolated rehearsal';end if;
end $$;
-- Minimal real tables' fixture setup, use stock_activity direct row (system
-- owner), with V2 disabled to isolate date guard. No production data.
insert into public.departments(department_code,department_name) values('PW-DEP','Synthetic');
insert into public.staff(staff_id,staff_name,staff_code,department_code,position) values('PW-ST','Synthetic','PW-ST','PW-DEP','salesman');
insert into public.locations(location_code,location_name) values('PP-01','Synthetic');
insert into public.products(product_code,product_name,unit,price_usd) values('PW-SKU','Synthetic','bottle',5);
insert into public.customers(customer_id,customer_name,active,location_code) values('PW-CUST','Synthetic',true,'PP-01');
-- The preceding fixture follows actual schema; exact invoice/payment minimums
-- are confirmed by running this on the isolated database.
insert into public.invoices(invoice_id,invoice_no,invoice_date,customer_id,customer_name_snapshot,salesperson_staff_id,salesperson_name_snapshot,payment_method,currency,exchange_rate,subtotal,discount,grand_total,amount_paid,outstanding,status,location_code)
values('PW-OLD','PW-OLD','2026-11-30','PW-CUST','Synthetic','PW-ST','Synthetic','Credit','USD',4000,20,0,20,0,20,'Unpaid','PP-01');
insert into public.invoice_lines(line_id,invoice_id,line_no,entry_type,product_code,display_product_code,product_name_snapshot,qty,unit_snapshot,unit_price,line_total)
values('PW-LINE','PW-OLD',1,'EXACT','PW-SKU','PW-SKU','Synthetic',4,'bottle',5,20);
insert into bb_accounting_period.control(managed_from,closed_through,ready) values('2026-11-01','2026-11-30',true);
do $test$
declare old_revision bigint;
begin
 select ledger_revision into old_revision from bb_accounting_period.control where singleton;
 begin
  update public.invoices set invoice_date='2026-12-01' where invoice_id='PW-OLD';
  raise exception 'MISSED move of closed invoice';
 exception when others then if sqlerrm not like 'Accounting period closed%' then raise;end if;end;
 begin
  update public.invoice_lines set qty=3 where line_id='PW-LINE';
  raise exception 'MISSED closed invoice item edit';
 exception when others then if sqlerrm not like 'Accounting period closed%' then raise;end if;end;
 begin
  delete from public.invoice_lines where line_id='PW-LINE';
  raise exception 'MISSED closed invoice detail deletion';
 exception when others then if sqlerrm not like 'Accounting period closed%' then raise;end if;end;
 if (select ledger_revision from bb_accounting_period.control where singleton)<>old_revision then raise exception 'Rejected writes did not rollback';end if;
 -- Authorized payment derivation of historical header remains editable; real
 -- payment row must use its own open business date and existing access RPC.
 update public.invoices set amount_paid=5,outstanding=15,status='Unpaid' where invoice_id='PW-OLD';
 if (select ledger_revision from bb_accounting_period.control where singleton)<=old_revision then raise exception 'Write did not invalidate proof';end if;
 perform bb_accounting_period.assert_open('2026-12-01');
end $test$;
select 'PASS: real invoice/date/detail guards, derived open-period balance and atomic rollback' result;
