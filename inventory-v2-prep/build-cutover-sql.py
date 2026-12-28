#!/usr/bin/env python3
"""Generate read-only opening fingerprint or a guarded one-transaction cutover.
This tool never connects to a database. Use only after isolated rehearsal,
verified backup, timed maintenance, and reviewed release clients.
"""
import argparse, datetime, pathlib, re

ROOT = pathlib.Path(__file__).resolve().parent
QUERY = (ROOT/'diagnostics/recorded-opening-preview.sql').read_text()
CTE = 'with\n'+QUERY.split('with\n',1)[1].split('-- SUMMARY PROJECTION',1)[0]
FINGERPRINT = "encode(sha256(convert_to((draft-'observedAt')::text,'UTF8')),'hex')"
# Lock every source of draft quantities, values and historical attributions,
# plus the document tables that would otherwise admit late stock postings.
TABLES = (
    'bb_batch_damage_reports','bb_flow_expiry','invoice_lines','invoices',
    'locations','products','purchase_items','purchases','sales_returns',
    'sales_stock_sync','stock_activity','stock_batch_items','stock_batches',
    'stock_customer_borrow_items','stock_customer_borrows','stock_cutover_state',
    'stock_damage_clear_allocations','stock_damage_exchange_items',
    'stock_damage_inventory_writeoffs','stock_damage_recovery_items',
    'stock_damage_recovery_payments','stock_movement_requests',
)
def literal(value):
    return "'"+str(value).replace("'","''")+"'"

def fingerprint_sql():
    summary=QUERY.split('-- SUMMARY PROJECTION',1)[1].split('select jsonb_build_object(',1)[1].split(') preview from document;',1)[0]
    return ("begin transaction isolation level repeatable read read only;\n"+CTE+
            "select jsonb_build_object("+summary+",'fingerprint',"+FINGERPRINT+
            ") preview from document;\nrollback;\n")

def activate_body(day, digest, backup, approval, clock_guard=True):
    """All arguments validated by CLI. clock_guard=False is ONLY for rollback test."""
    if clock_guard:
        clock = f"if (clock_timestamp() at time zone 'Asia/Phnom_Penh')::date<>date {literal(day)} then raise exception 'Activation requires the approved Cambodia business date';end if;"
    else:
        clock = "if current_setting('bb_test.rehearsal',true) is distinct from 'approved-empty-branch' then raise exception 'Synthetic clock guard';end if;"
    return f"""
set local lock_timeout='5s';
set local statement_timeout='120s';
select pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
lock table {', '.join('public.'+t for t in TABLES)} in share mode;
lock table bb_inventory_v2.control in access exclusive mode;
do $activate$
declare draft_doc jsonb; draft_hash text; result jsonb; snapshot_id text;
begin
 {clock}
 if not exists(select from bb_inventory_v2.control where singleton and not enabled and cutover is null and snapshot_ref is null)
 or exists(select from bb_inventory_v2.event) or exists(select from bb_inventory_v2.pool) or exists(select from bb_inventory_v2.lot)
 or exists(select from bb_inventory_v2.opening_approval) then
  raise exception 'Candidate must be installed, unseeded and disabled';
 end if;
 {CTE}
 select document.draft,{FINGERPRINT} into draft_doc,draft_hash from document;
 if draft_doc->'blockingChecks'<>'{{}}'::jsonb then
  raise exception 'Opening has structural blockers: %',draft_doc->'blockingChecks';
 end if;
 if draft_hash is distinct from {digest} then raise exception 'Opening fingerprint changed; refresh and approve a new snapshot';end if;
 snapshot_id:='inventory-v2-{day}-'||draft_hash;
 result:=bb_inventory_v2.seed_approved_opening(date {literal(day)},snapshot_id,
  draft_doc->'pools',draft_doc->'lots',draft_doc->'legacy',draft_doc->'obligations',
  draft_doc->'damage',draft_doc->'held',
  jsonb_build_object('backupRef',{literal(backup)},'approvalRef',{literal(approval)},'fingerprint',draft_hash,
   'observedAt',draft_doc->'observedAt','quantityDrift',draft_doc->'quantityDrift','expiryEvidence',draft_doc->'expiryEvidence')::text);
 if result->>'enabled' is distinct from 'false' or exists(select from bb_inventory_v2.event)
 or (select count(*) from bb_inventory_v2.legacy_sale_basis)<>jsonb_array_length(draft_doc->'legacy')
 or (select count(*) from bb_inventory_v2.pool)<>jsonb_array_length(draft_doc->'pools')
 or (select count(*) from bb_inventory_v2.lot)<>jsonb_array_length(draft_doc->'lots') then
  raise exception 'Opening seed verification failed';
 end if;
 perform bb_inventory_v2.assert_balanced();
 update bb_inventory_v2.control set enabled=true where singleton and not enabled and snapshot_ref=snapshot_id;
 if not found then raise exception 'Activation guard changed';end if;
end $activate$;
select c.enabled,c.cutover,c.locked_through,c.snapshot_ref,
 (select sum(qty) from bb_inventory_v2.pool where pool_key='GOOD') good_qty,
 (select sum(value_usd) from bb_inventory_v2.pool where pool_key='GOOD') good_value_usd,
 (select count(*) from bb_inventory_v2.event) events
from bb_inventory_v2.control c where singleton;
"""
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('mode',choices=['fingerprint','activate'])
    p.add_argument('--date',type=datetime.date.fromisoformat)
    p.add_argument('--fingerprint')
    p.add_argument('--backup-ref')
    p.add_argument('--approval-ref')
    p.add_argument('--maintenance-confirmed',action='store_true')
    p.add_argument('--release-clients-confirmed',action='store_true')
    a=p.parse_args()
    if a.mode=='fingerprint':
        print(fingerprint_sql());return
    if (not a.date or a.date.day!=1 or not re.fullmatch(r'[a-f0-9]{64}',a.fingerprint or '')
       or not (a.backup_ref and a.backup_ref.strip() and a.approval_ref and a.approval_ref.strip())
       or not a.maintenance_confirmed or not a.release_clients_confirmed):
        p.error('Activation requires a month-start date, approved opening fingerprint, verified backup and approval references, and maintenance/release-client confirmations.')
    print('begin;\n'+activate_body(a.date,literal(a.fingerprint),a.backup_ref,a.approval_ref)+'\ncommit;')
if __name__=='__main__': main()
