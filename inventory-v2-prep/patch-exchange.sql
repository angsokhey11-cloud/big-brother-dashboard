-- Exact observed exchange receiving definition; isolated candidate only.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_stock_receive_damage_exchange(jsonb)'::regprocedure); old_d text;
begin
 if md5(d)<>'6548f260f14a5f28f0fdee0ea11d4d7a' then raise exception 'Legacy exchange definition changed';end if;
 old_d:=d;
 d:=replace(d,'  if v_request_id is null then',$new$  if (select enabled from bb_inventory_v2.control where singleton) and v_request_id is null then raise exception 'Unified exchange requires request ID';end if;
  if v_request_id is null then$new$);
 if d=old_d then raise exception 'Exchange request ID anchor missing';end if;
 old_d:=d;
 d:=replace(d,'  if found then',$new$  if found then
    if (select enabled from bb_inventory_v2.control where singleton) and
      (v_existing.created_by is distinct from auth.uid() or v_existing.response_payload->>'requestFingerprint' is distinct from md5(p_payload::text)
       or v_existing.response_payload->>'movementType' is distinct from 'DAMAGE_EXCHANGE_RECEIVE') then raise exception 'Exchange request ID reused';end if;
$new$);
 if d=old_d then raise exception 'Exchange retry anchor missing';end if;
 old_d:=d;
 d:=replace(d,'  v_movement_id :=',$new$  if (select enabled from bb_inventory_v2.control where singleton) then
    return bb_inventory_v2.save_exchange_receipt(p_payload,v_request_id,v_activity_date,v_location_code,coalesce(v_location_name,v_location_code),v_controller_id,v_controller_name,v_reference_no,v_note);
  end if;
  v_movement_id :=$new$);
 if d=old_d then raise exception 'Exchange route anchor missing';end if;
 execute d;
end $patch$;
commit;
