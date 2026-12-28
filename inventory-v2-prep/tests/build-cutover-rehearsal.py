"""Synthetic-only generated rollback test of the final cutover body.
Run explicitly on the empty isolated database. No production access.
"""
import datetime
from pathlib import Path
import runpy
import sys
root=Path(__file__).resolve().parents[1]
b=runpy.run_path(str(root/'build-cutover-sql.py'))
day=datetime.date.fromisoformat(sys.argv[1])
assert day.day==1
fixture=(root/'tests/staging-opening-rehearsal.sql').read_text().split(' -- Test approved valuation:')[0]
print(fixture+'\nend $$;')
print(b['CTE']+"select set_config('bb_test.draft_hash',"+b['FINGERPRINT']+",true) from document;")
# The only difference from the activation body is a synthetic clock guard
# and deriving the expected digest from this synthetic document.
body=b['activate_body'](day,"current_setting('bb_test.draft_hash',true)",'synthetic-backup','synthetic-approval',clock_guard=False)
# First prove a different digest rejects the otherwise valid snapshot.
wrong=b['activate_body'](day,"'bad-fingerprint'",'synthetic-backup','synthetic-approval',clock_guard=False)
block=wrong.split('do $activate$',1)[1].split('end $activate$;',1)[0]+'end $activate$;'
print("do $check$begin execute $sql$do $activate$"+block+"$sql$;raise exception 'Incorrect fingerprint accepted';exception when others then if sqlerrm not like 'Opening fingerprint changed%' then raise;end if;end $check$;")
print("do $$begin if exists(select from bb_inventory_v2.pool) then raise exception 'Rejected snapshot left data';end if;end $$;")
print(body)
print("""do $$begin
 if not exists(select from bb_inventory_v2.control where singleton and enabled and snapshot_ref is not null)
 or (select count(*) from bb_inventory_v2.opening_approval)<>1
 or exists(select from bb_inventory_v2.event) then raise exception 'Activation rehearsal failed';end if;
end $$;
select 'PASS guarded cutover rehearsal' result;
rollback;""")
