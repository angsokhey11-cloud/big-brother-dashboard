"""Run the real legacy writers, generate the recorded opening, then seed in a rollback test.
Run only against the empty isolated schema. Never targets or connects to production.
"""
from pathlib import Path
import sys
root=Path(__file__).resolve().parents[1]
fixture=(root/'tests/staging-opening-rehearsal.sql').read_text()
fixture=fixture.split(' -- Test approved valuation:')[0]
fixture=fixture.replace('do $$\ndeclare cut','do $$\n#variable_conflict use_column\ndeclare cut')
fixture=fixture.replace('p jsonb;r jsonb;batch text;', 'preview jsonb;p jsonb;r jsonb;batch text;',1)
query=(root/'diagnostics/recorded-opening-preview.sql').read_text().split('with\n',1)[1].split('-- SUMMARY PROJECTION',1)[0]
print(fixture+'\nwith\n'+query+'''
select draft into preview from document;
if preview->'blockingChecks'<>'{}'::jsonb then raise exception 'Recorded opening requires review: %',preview->'blockingChecks';end if;
r:=bb_inventory_v2.seed_approved_opening(cut,'synthetic-recorded-opening',preview->'pools',preview->'lots',preview->'legacy',preview->'obligations',preview->'damage',preview->'held','synthetic approval');
if r->>'enabled'<>'false' or exists(select from bb_inventory_v2.event) then raise exception 'Draft activated or generated history';end if;
raise notice 'Recorded opening seeded: %, held: %, drift: %',r,preview->'held',preview->'quantityDrift';
end $$;
select 'PASS recorded opening' result,(select count(*) from bb_inventory_v2.pool) pools,(select count(*) from bb_inventory_v2.lot) lots,(select enabled from bb_inventory_v2.control) enabled;
rollback;
''')
