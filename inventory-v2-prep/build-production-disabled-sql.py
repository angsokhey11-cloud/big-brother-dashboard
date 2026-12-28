#!/usr/bin/env python3
"""Reproduce the approved 28-Dec-2026 disabled-only installation.
Offline only; no DB client, no seeding, no activation, no production restore.
"""
import argparse
from pathlib import Path
import re
import subprocess
import sys
import tempfile
ROOT=Path(__file__).resolve().parent
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('output',type=Path)
p.add_argument('--approved-disabled-only',action='store_true',required=True)
a=p.parse_args()
assert not a.output.exists(), 'Refusing to overwrite any file'
with tempfile.TemporaryDirectory() as tmp:
    staged=Path(tmp)/'candidate.sql'
    subprocess.run([sys.executable,str(ROOT/'build-candidate-sql.py'),str(staged)],check=True)
    q=staged.read_text(encoding='utf-8')
s='\n'.join(p.read_text(encoding='utf-8') for p in ROOT.glob('*.sql'))
names=set(re.findall(r"'((?:public|private)\.bb_\w+\([\w, ]*\))'",s))|{'public.bb_stock_clear_damaged(jsonb)','public.bb_stock_clear_damaged_sources_v1(jsonb)'}
assert len(names)==46
archive="""create table bb_inventory_v2.preinstall_rpc_backup (
 signature text primary key, definition text not null, source_md5 text not null,
 owner_name name not null, acl aclitem[], archived_at timestamptz not null default now()
);
alter table bb_inventory_v2.preinstall_rpc_backup enable row level security;
revoke all on bb_inventory_v2.preinstall_rpc_backup from public,anon,authenticated;
insert into bb_inventory_v2.preinstall_rpc_backup(signature,definition,source_md5,owner_name,acl)
select x.signature,pg_get_functiondef(p.oid),md5(pg_get_functiondef(p.oid)),pg_get_userbyid(p.proowner),p.proacl
from unnest(array["""+','.join("'"+x+"'" for x in sorted(names))+"""]) x(signature)
join pg_proc p on p.oid=to_regprocedure(x.signature);
do $$begin if (select count(*) from bb_inventory_v2.preinstall_rpc_backup)<>46 then raise exception 'Incomplete pre-install RPC archive';end if;end $$;
"""
q=q.replace('-- REVIEW ONLY: disabled Inventory V2 candidate. Do not execute on production.', '-- Approved disabled-only install; no seed, activation or business data changes.',1)
q=q.replace('begin;\n',"begin;\nset local lock_timeout='5s';\nset local statement_timeout='120s';\n",1)
marker='revoke all on schema bb_inventory_v2 from public, anon, authenticated;'
assert q.count(marker)==1
q=q.replace(marker,marker+'\n'+archive,1)
with a.output.open('x',encoding='utf-8',newline='\n') as handle:handle.write(q)
print('PASS guarded disabled-only install with 46 private pre-install RPC definitions')
