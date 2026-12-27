-- Exact observed legacy Accounting payment writer; no production execution.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_damage_record_recovery_payment(jsonb)'::regprocedure); old_d text; marker text;
begin
 if md5(d)<>'dcc0c6d22d6b3bbb5c35180b416fb03d' then raise exception 'Legacy recovery payment definition changed';end if;
 old_d:=d;
 d:=replace(d,'  v_next integer;','  v_next integer; v_response jsonb;');
 if d=old_d then raise exception 'Recovery response declaration missing';end if;
 old_d:=d;marker:=E'  if\r\n    v_recovery_item_id';
 d:=replace(d,marker,$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    v_response:=bb_inventory_v2.recovery_retry(p_payload);
    if v_response is not null then return v_response;end if;
  end if;
$new$||marker);
 if d=old_d then raise exception 'Recovery retry anchor missing';end if;
 old_d:=d;marker:=E'  return\r\n';
 d:=replace(d,marker,'  v_response :='||E'\n');
 if d=old_d then raise exception 'Recovery response anchor missing';end if;
 old_d:=d;marker:=E'\r\nend;';
 d:=replace(d,marker,$new$
  if (select enabled from bb_inventory_v2.control where singleton) then
    v_response:=bb_inventory_v2.link_recovery_payment(p_payload,v_payment_id,v_response);
  end if;
  return v_response;
$new$||marker);
 if d=old_d then raise exception 'Recovery verification anchor missing';end if;
 execute d;
end $patch$;
commit;
