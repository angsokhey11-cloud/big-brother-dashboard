-- Exact observed catalog sources; no execution against production.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_clear_damaged_v2(jsonb)'::regprocedure); old_d text;
begin
 if md5(d)<>'3c51ff3dd9ccdbaa1974b2f0fd4a9ad1' then raise exception 'Legacy damage clearance definition changed';end if;
 old_d:=d;
 d:=replace(d,'  /* BB_DAMAGE_CLEAR_SOURCE_ROUTING_V1 */',$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    return bb_inventory_v2.save_damage_clearance(p_payload,v_type,v_type_label,v_client_id,v_client_name,v_exchange_document_no,v_recovery_document_no);
  end if;
  /* BB_DAMAGE_CLEAR_SOURCE_ROUTING_V1 */$new$);
 if d=old_d then raise exception 'Damage clearance route anchor missing';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_damage_post_inventory_writeoff(jsonb)'::regprocedure); old_d text; marker text;
begin
 if md5(d)<>'0262bd5a63a370c6d5168d0a963e1e92' then raise exception 'Legacy writeoff definition changed';end if;
 old_d:=d;
 d:=replace(d,'  if exists (',$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    perform pg_advisory_xact_lock(hashtext('BIG_BROTHER_INVENTORY_WRITEOFF_ID'));
  end if;
  if exists ($new$);
 if d=old_d then raise exception 'Writeoff lock anchor missing';end if;
 old_d:=d;
 marker:=E'  if\r\n    coalesce(\r\n      v_writeoff_value';
 d:=replace(d,marker,$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    perform bb_inventory_v2.assert_writeoff_basis(v_transaction_id,v_writeoff_date,v_qty,v_writeoff_value);
  end if;
$new$||marker);
 if d=old_d then raise exception 'Writeoff basis anchor missing';end if;
 old_d:=d;
 marker:=E'  return\r\n';
 d:=replace(d,marker,$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    perform bb_inventory_v2.verify_writeoff(v_writeoff_id,v_writeoff_date,auth.uid());
  end if;
$new$||marker);
 if d=old_d then raise exception 'Writeoff verification anchor missing';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_damage_post_zero_writeoff_v1(jsonb)'::regprocedure); old_d text;
begin
 if md5(d)<>'af557402ba85f204610c316846c31a32' then raise exception 'Legacy zero writeoff definition changed';end if;
 old_d:=d;
 d:=replace(d,$old$ AND source_entity_type='BB_DAMAGE_CLEAR_SOURCE'
 AND source_id='ZERO_COST'$old$,$new$ AND ((source_entity_type='BB_DAMAGE_CLEAR_SOURCE' AND source_id='ZERO_COST' AND NOT (select enabled from bb_inventory_v2.control where singleton))
 OR ((select enabled from bb_inventory_v2.control where singleton) AND source_entity_type='BB_DAMAGE_CLEAR_UNIFIED'))$new$);
 if d=old_d then raise exception 'Zero writeoff source anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$coalesce(v_activity.unit_cost,0)<>0$old$,$new$(NOT (select enabled from bb_inventory_v2.control where singleton) AND coalesce(v_activity.unit_cost,0)<>0)$new$);
 if d=old_d then raise exception 'Zero writeoff value anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$ IF EXISTS(SELECT 1 FROM public.stock_damage_inventory_writeoffs$old$,$new$ IF (select enabled from bb_inventory_v2.control where singleton) THEN
  PERFORM bb_inventory_v2.assert_writeoff_basis(v_transaction_id,v_date,v_activity.qty,0);
 END IF;
 IF EXISTS(SELECT 1 FROM public.stock_damage_inventory_writeoffs$new$);
 if d=old_d then raise exception 'Zero writeoff basis anchor missing';end if;
 old_d:=d;
 d:=replace(d,' RETURN jsonb_build_object(',$new$ IF (select enabled from bb_inventory_v2.control where singleton) THEN
  PERFORM bb_inventory_v2.verify_writeoff(v_id,v_date,auth.uid());
 END IF;
 RETURN jsonb_build_object($new$);
 if d=old_d then raise exception 'Zero writeoff verification anchor missing';end if;
 execute d;
end $patch$;
commit;
