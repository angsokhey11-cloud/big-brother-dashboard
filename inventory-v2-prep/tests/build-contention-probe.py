"""Generate an ephemeral, rollback-only two-session probe for the empty branch."""
from pathlib import Path
s=Path(__file__).with_name('staging-interruption.sql').read_text()
s=s[s.index('select set_config'):s.index("  if not (with locks")]
s=s.replace('select set_config','perform set_config').replace('select bb_inventory_v2.seed_opening','perform bb_inventory_v2.seed_opening').replace('do $$begin','begin').replace('end $$;','end;').replace('do $$','')
print("""create function bb_inventory_v2.rehearsal_probe() returns jsonb
language plpgsql security invoker set search_path=public,pg_catalog as $probe$
declare outcome text;
begin

 begin
"""+s+"""
  if (select count(*) from bb_inventory_v2.event)<>1 then raise exception 'Missing purchase';end if;
  perform pg_sleep(7);
  outcome:='held';
 end;
 end;
 raise exception 'force rollback' using errcode='P9011';
 exception when sqlstate 'P9011' then null; end;
 if exists(select from public.stock_activity) or exists(select from bb_inventory_v2.event) or exists(select from auth.users) then raise exception 'Residual test rows';end if;
 return jsonb_build_object('outcome',outcome,'pid',pg_backend_pid());
end $probe$;
revoke all on function bb_inventory_v2.rehearsal_probe() from public,anon,authenticated;
""")
# The second test executes the same purchase while another session holds
# the SKU lock. A lock timeout must roll back the full receipt before retry.
source=Path(__file__).with_name('staging-interruption.sql').read_text()
print("""create function bb_inventory_v2.rehearsal_retry() returns jsonb
language plpgsql security invoker set search_path=public,pg_catalog as $probe$
declare outcome text;
begin
 begin
"""+s.replace('  r:=public.bb_flow_save(p);',"""  perform set_config('lock_timeout','600ms',true);
  r:=public.bb_flow_save(p);""")+"""
  raise exception 'Expected blocked SKU';
 exception when lock_not_available then
  if position('lock timeout' in sqlerrm)=0 then raise;end if;
  outcome:='blocked';
"""+source[source.index(" end;\n if exists(select from public.stock_activity)"):source.index("end $$;\nselect 'PASS'")]+"""
 end;
 raise exception 'force rollback' using errcode='P9011';
 exception when sqlstate 'P9011' then null;end;
 if exists(select from public.stock_activity) or exists(select from bb_inventory_v2.event) or exists(select from auth.users) then raise exception 'Residual test rows';end if;
 return jsonb_build_object('outcome',outcome,'retry','posted once','pid',pg_backend_pid());
end $probe$;
revoke all on function bb_inventory_v2.rehearsal_retry() from public,anon,authenticated;
""")
