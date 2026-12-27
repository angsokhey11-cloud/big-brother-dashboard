-- No production deployment. The original V1 routes are retained unchanged
-- while disabled; old clients cannot bypass the new canonical claim writer.
begin;
do $patch$
declare name text;digest text;d text;old_d text;
begin
 for name,digest in values ('bb_stock_clear_damaged','44a626417c8f5ea8b25049493bd9d5b9'),('bb_stock_clear_damaged_sources_v1','7080d9962627b117729a8769cdf479bd') loop
  d:=pg_get_functiondef(('public.'||name||'(jsonb)')::regprocedure);
  if md5(d)<>digest then raise exception 'Legacy definition changed: %',name;end if;
  old_d:=d;d:=replace(d,$old$  perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));$old$,$new$  perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
  if (select enabled from bb_inventory_v2.control where singleton) then
    raise exception 'Inventory V2 requires the current Damage Clearance workflow. Refresh or update your application.';
  end if;$new$);
  if d=old_d then raise exception 'Obsolete clearance route guard missing';end if;
  execute d;
 end loop;
end $patch$;
commit;
