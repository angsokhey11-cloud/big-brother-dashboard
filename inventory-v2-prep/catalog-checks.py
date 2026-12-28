"""Use the same reviewed catalog checks for diagnostics and the install guard."""
from pathlib import Path
import sys

ROOT=Path(__file__).resolve().parent

def catalog_queries():
    raw=(ROOT/'catalog-preflight.sql').read_text(encoding='utf-8')
    statements=[q.strip() for q in raw.split(';\n') if 'with expected(' in q]
    if len(statements)!=2: raise RuntimeError('Unexpected catalog-preflight structure')
    return statements

def summary():
    # One result set for clients which only return the last SELECT.
    q1,q2=catalog_queries()
    return ("with writer_check as ("+q1+"), rpc_check as ("+q2+")\n"
            "select (select count(*) from writer_check where status='MATCH') as stock_writer_matches,\n"
            "(select coalesce(jsonb_agg(to_jsonb(w)), '[]'::jsonb) from writer_check w where status<>'MATCH') as stock_writer_differences,\n"
            "(select count(*) from rpc_check where status='MATCH') as additional_rpc_matches,\n"
            "(select coalesce(jsonb_agg(to_jsonb(r)), '[]'::jsonb) from rpc_check r where status<>'MATCH') as additional_rpc_differences,\n"
            "to_regnamespace('bb_inventory_v2') is null as candidate_not_installed")

def guard():
    return ("do $bb_catalog_guard$ declare s record; begin\n"
            "select * into s from ("+summary()+") report;\n"
            "if not s.candidate_not_installed or s.stock_writer_matches<>30 or s.additional_rpc_matches<>8\n"
            "or s.stock_writer_differences<>'[]'::jsonb or s.additional_rpc_differences<>'[]'::jsonb then\n"
            "raise exception 'Inventory V2 pre-install catalog mismatch: %',row_to_json(s);\n"
            "end if; end $bb_catalog_guard$;")

if __name__=='__main__':
    if sys.argv[1:]==['--guard']:
        print(guard())
    elif not sys.argv[1:]:
        print('begin read only;\n'+summary()+';\nrollback;')
    else: raise SystemExit('Usage: catalog-checks.py [--guard]')
