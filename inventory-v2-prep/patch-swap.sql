-- Run only in isolated schema; exact live source lease captured read-only.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_save_adjustment(jsonb)'::regprocedure); old_d text;
begin
 if md5(d)<>'0433e7f0a6e44cb4f77342aef6fb5c86' then raise exception 'Legacy adjustment definition changed';end if;
 old_d:=d;
 d:=replace(d,$old$  perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));$old$,$new$  perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
  if p_payload->>'adjustmentType'='EXPIRY' then
    return bb_inventory_v2.adjust_expiry(p_payload);
  end if;$new$);
 if d=old_d then raise exception 'Expiry adjustment route missing';end if;
 old_d:=d;
 d:=replace(d,'  if v_request_id is null then',$new$  if (select enabled from bb_inventory_v2.control where singleton) and v_request_id is null then raise exception 'Unified adjustment requires request ID';end if;
  if v_request_id is null then$new$);
 if d=old_d then raise exception 'Adjustment request ID anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$  if found then
    return v_existing.response_payload||
      jsonb_build_object('duplicate',true,'requestId',v_request_id);
  end if;$old$,$new$  if found then
    if (select enabled from bb_inventory_v2.control where singleton) and
      (v_existing.created_by is distinct from auth.uid() or v_existing.response_payload->>'requestFingerprint' is distinct from md5(p_payload::text))
    then raise exception 'Stock swap request ID reused with different data or actor';end if;
    return v_existing.response_payload||
      jsonb_build_object('duplicate',true,'requestId',v_request_id);
  end if;$new$);
 if d=old_d then raise exception 'Adjustment duplicate anchor missing';end if;
 old_d:=d;
 d:=replace(d,$old$  -- Validate the complete swap before writing anything.$old$,$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    return bb_inventory_v2.save_legacy_swap(p_payload,v_request_id,v_activity_date,v_location_code,coalesce(v_location_name,v_location_code),
     v_controller_id,v_controller_name,v_reason_code,v_reason_name,v_reference_no,v_note);
  end if;
  -- Validate the complete swap before writing anything.$new$);
 if d=old_d then raise exception 'Adjustment active route anchor missing';end if;
 execute d;
end $patch$;
commit;
