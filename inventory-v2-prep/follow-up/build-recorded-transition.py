#!/usr/bin/env python3
"""Print a guarded recorded-register transition; never connects or activates.
Run only against the fully reviewed candidate and freshly frozen production
register, after a verified recoverable backup and compatible release clients.
"""
import argparse
import datetime as dt
import importlib.util
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("original_cutover", ROOT / "build-cutover-sql.py")
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)

def exact_replace(source, old, new):
    if source.count(old) != 1:
        raise RuntimeError("Original cutover generator changed; review anchors")
    return source.replace(old, new)

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--month", type=dt.date.fromisoformat, required=True)
    p.add_argument("--first-historical-month", type=dt.date.fromisoformat, required=True)
    p.add_argument("--opening-fingerprint", required=True)
    p.add_argument("--transition-fingerprint", required=True)
    p.add_argument("--historical-cogs-fingerprint", required=True)
    p.add_argument("--historical-opening-fingerprint", required=True)
    p.add_argument("--backup-ref", required=True)
    p.add_argument("--approval-ref", required=True)
    p.add_argument("--maintenance-confirmed", action="store_true")
    p.add_argument("--release-clients-confirmed", action="store_true")
    p.add_argument("--historical-policy-approved", action="store_true")
    p.add_argument("--historical-opening-approved", action="store_true")
    a = p.parse_args()
    if (a.month.day != 1 or a.first_historical_month.day != 1
        or a.first_historical_month >= a.month
        or not all(re.fullmatch(r"[a-f0-9]{64}", fp) for fp in
                   (a.opening_fingerprint,a.transition_fingerprint,a.historical_cogs_fingerprint,a.historical_opening_fingerprint))
        or not a.backup_ref.strip() or not a.approval_ref.strip()
        or not (a.maintenance_confirmed and a.release_clients_confirmed and a.historical_policy_approved and a.historical_opening_approved)):
        p.error("Month boundaries, four exact fingerprints, backup/approval references and confirmations are mandatory.")
    lit = base.literal
    sql = base.activate_body(a.month, lit(a.opening_fingerprint), a.backup_ref, a.approval_ref)
    # Do not weaken the original month-boundary generator. This separate
    # strategy allows adoption later that same accounting month only.
    old = f"if (clock_timestamp() at time zone 'Asia/Phnom_Penh')::date<>date {lit(a.month)} then raise exception 'Activation requires the approved Cambodia business date';end if;"
    new = f"if date_trunc('month',clock_timestamp() at time zone 'Asia/Phnom_Penh')::date<>date {lit(a.month)} then raise exception 'Transition requires the approved Cambodia business month';end if;"
    sql = exact_replace(sql, old, new)
    sql = exact_replace(sql, " result:=bb_inventory_v2.seed_approved_opening(",
        f""" perform bb_inventory_v2.capture_transition(date {lit(a.month)},snapshot_id,{lit(a.transition_fingerprint)});
 perform bb_inventory_v2.capture_historical_cogs(snapshot_id,date {lit(a.first_historical_month)},date {lit(a.month)},{lit(a.historical_cogs_fingerprint)});
 perform bb_inventory_v2.capture_historical_opening(snapshot_id,date {lit(a.first_historical_month)},date {lit(a.month)},{lit(a.historical_opening_fingerprint)});
 result:=bb_inventory_v2.seed_approved_opening(""")
    sql = exact_replace(sql, "'observedAt',draft_doc->'observedAt','quantityDrift'",
        f"'transitionFingerprint',{lit(a.transition_fingerprint)},'historicalCOGSFingerprint',{lit(a.historical_cogs_fingerprint)},'historicalOpeningFingerprint',{lit(a.historical_opening_fingerprint)},'observedAt',draft_doc->'observedAt','quantityDrift'")
    sql = exact_replace(sql, " update bb_inventory_v2.control set enabled=true",
        f" perform bb_inventory_v2.prepare_historical_batch_policy(snapshot_id,{lit(a.approval_ref)});\n update bb_inventory_v2.control set enabled=true")
    # Original asserts canonical pools/lots, old cost basis and empty events;
    # post-seed assertions add exact policy/baseline evidence before commit.
    sql = exact_replace(sql, " if not found then raise exception 'Activation guard changed';end if;",
        """ if not found then raise exception 'Activation guard changed';end if;
 if not exists(select from bb_inventory_v2.historical_batch_policy where snapshot_ref=snapshot_id)
 or exists(select from bb_inventory_v2.event)
 or exists(select from bb_inventory_v2.month_beginning_stock(date '"""+a.month.isoformat()+"""') m where least(m.warehouse_qty,m.batch_qty,m.damage_qty)<0)
 then raise exception 'Transition policy or reconstructed month opening failed';end if;""")
    print("begin;\n"+sql+"\ncommit;")

if __name__=="__main__":
    main()
