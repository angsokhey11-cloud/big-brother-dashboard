CREATE OR REPLACE FUNCTION public.bb_stock_edit_batch_header(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_batch_id text:=trim(coalesce(p_payload->>'batchId',''));
  v_salesman_id text:=trim(coalesce(p_payload->>'salesmanStaffId',''));
  v_driver_id text:=trim(coalesce(p_payload->>'driverStaffId',''));
  v_driver2_id text:=nullif(trim(coalesce(p_payload->>'driver2StaffId','')),'');
  v_new_location text:=trim(coalesce(p_payload->>'locationCode',''));
  v_request_id text:=nullif(trim(coalesce(p_payload->>'requestId','')),'');
  v_reason text:=nullif(trim(coalesce(p_payload->>'reason','')),'');
  v_batch public.stock_batches%rowtype;
  v_existing public.stock_batch_edit_audit%rowtype;
  v_old_location text;
  v_old_location_name text;
  v_new_location_name text;
  v_salesman_name text;
  v_driver_name text;
  v_driver2_name text;
  v_editor_user uuid:=auth.uid();
  v_editor_staff_id text;
  v_editor_name text;
  v_before jsonb;
  v_after jsonb;
  v_audit_id bigint;
  v_revision text;
begin
  if not public.bb_is_active_user()
     or not public.bb_has_module_access('Stock Management','edit') then
    raise exception 'Batch Edit access denied';
  end if;

  if not public.bb_stock_ready_internal() then
    raise exception 'Stock Supabase cutover is not ready yet';
  end if;

  perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));

  if v_batch_id='' then raise exception 'Batch ID is required'; end if;
  if v_salesman_id='' then raise exception 'Salesman is required'; end if;
  if v_driver_id='' then raise exception 'Driver 1 is required'; end if;
  if v_new_location='' then raise exception 'Batch Location is required'; end if;
  if v_reason is null or length(v_reason)<3 then
    raise exception 'Correction Reason is required';
  end if;

  if v_request_id is null then
    v_request_id:='BATCHHDR-'||
      to_char(clock_timestamp() at time zone 'Asia/Phnom_Penh','YYYYMMDDHH24MISSMS')||
      '-'||substr(md5(random()::text),1,6);
  end if;

  select *
  into v_existing
  from public.stock_batch_edit_audit
  where request_id=v_request_id;

  if found then
    return jsonb_build_object(
      'success',true,'duplicate',true,'batchId',v_existing.batch_id,
      'editId',v_existing.edit_id,'requestId',v_existing.request_id
    );
  end if;

  select *
  into v_batch
  from public.stock_batches
  where batch_id=v_batch_id
  for update;

  if not found then raise exception 'Batch % was not found',v_batch_id; end if;
  if upper(coalesce(v_batch.status,'')) in ('CLOSED','CANCELLED','CANCELED') then
    raise exception 'Batch % is closed/cancelled and cannot be edited',v_batch_id;
  end if;

  if not public.bb_has_location_access(v_batch.location_code)
     or not public.bb_has_location_access(v_new_location) then
    raise exception 'Batch Location access denied';
  end if;

  if exists(select 1 from public.invoices i where i.batch_id=v_batch_id)
     and (v_salesman_id is distinct from coalesce(v_batch.salesman_staff_id,'')
          or v_new_location is distinct from coalesce(v_batch.location_code,'')) then
    raise exception 'Salesman and Location cannot be changed after an Invoice has been created for this Batch. Driver corrections remain allowed.';
  end if;

  if exists(
    select 1 from public.stock_batch_items i
    where i.batch_id=v_batch_id
      and (
        greatest(coalesce(i.issued_qty,0)-coalesce(i.pending_qty_snapshot,0),0)>0.000001
        or coalesce(i.sold_qty_snapshot,0)>0.000001
        or coalesce(i.back_sale_qty,0)>0.000001
        or coalesce(i.damaged_qty,0)>0.000001
        or coalesce(i.other_out_qty,0)>0.000001
      )
  ) and (v_salesman_id is distinct from coalesce(v_batch.salesman_staff_id,'')
          or v_new_location is distinct from coalesce(v_batch.location_code,'')) then
    raise exception 'Salesman and Location cannot be changed after stock has been used. Driver corrections remain allowed.';
  end if;

  select s.staff_name into v_salesman_name
  from public.staff s
  where s.staff_id=v_salesman_id
    and lower(coalesce(s.status,'active'))='active'
    and lower(coalesce(s.position,''))='salesman';
  if not found then raise exception 'Salesman was not found or is inactive'; end if;

  select s.staff_name into v_driver_name
  from public.staff s
  where s.staff_id=v_driver_id
    and lower(coalesce(s.status,'active'))='active';
  if not found then raise exception 'Driver 1 was not found or is inactive'; end if;

  if v_driver2_id is not null then
    select s.staff_name into v_driver2_name
    from public.staff s
    where s.staff_id=v_driver2_id
      and lower(coalesce(s.status,'active'))='active';
    if not found then raise exception 'Driver 2 was not found or is inactive'; end if;
    if v_driver2_id=v_driver_id then
      raise exception 'Driver 2 must be different from Driver 1';
    end if;
  end if;

  select l.location_name into v_new_location_name
  from public.locations l
  where l.location_code=v_new_location and coalesce(l.active,true)=true;
  if not found then raise exception 'Batch Location % is not active',v_new_location; end if;

  if v_salesman_id=coalesce(v_batch.salesman_staff_id,'')
     and v_driver_id=coalesce(v_batch.driver_staff_id,'')
     and coalesce(v_driver2_id,'')=coalesce(v_batch.driver2_staff_id,'')
     and v_new_location=coalesce(v_batch.location_code,'') then
    raise exception 'No Batch routing changes were made';
  end if;

  v_old_location:=trim(coalesce(v_batch.location_code,''));
  v_old_location_name:=coalesce(v_batch.location_name_snapshot,v_old_location);

  select u.staff_id into v_editor_staff_id
  from public.app_users u
  where u.user_id=v_editor_user and u.active=true
  limit 1;

  if v_editor_staff_id is not null then
    select s.staff_name into v_editor_name
    from public.staff s where s.staff_id=v_editor_staff_id limit 1;
  end if;
  v_editor_name:=coalesce(v_editor_name,'BIG BROTHER Admin');

  v_before:=jsonb_build_object(
    'salesmanStaffId',coalesce(v_batch.salesman_staff_id,''),
    'salesmanName',coalesce(v_batch.salesman_name_snapshot,''),
    'driverStaffId',coalesce(v_batch.driver_staff_id,''),
    'driverName',coalesce(v_batch.driver_name_snapshot,''),
    'driver2StaffId',coalesce(v_batch.driver2_staff_id,''),
    'driver2Name',coalesce(v_batch.driver2_name_snapshot,''),
    'locationCode',v_old_location,
    'locationName',v_old_location_name
  );

  update public.stock_batches
  set salesman_staff_id=v_salesman_id,
      salesman_name_snapshot=v_salesman_name,
      driver_staff_id=v_driver_id,
      driver_name_snapshot=v_driver_name,
      driver2_staff_id=v_driver2_id,
      driver2_name_snapshot=v_driver2_name,
      location_code=v_new_location,
      location_name_snapshot=v_new_location_name,
      updated_at=now(),
      source_updated_at=now()
  where batch_id=v_batch_id;

  update public.stock_activity a
  set salesman_staff_id=v_salesman_id,
      salesman_name_snapshot=v_salesman_name,
      driver_staff_id=v_driver_id,
      driver_name_snapshot=v_driver_name,
      driver2_staff_id=v_driver2_id,
      driver2_name_snapshot=v_driver2_name,
      from_location_code=case
        when a.from_location_code=v_old_location and upper(coalesce(a.from_bucket,'')) like 'BATCH%'
        then v_new_location else a.from_location_code end,
      to_location_code=case
        when a.to_location_code=v_old_location and upper(coalesce(a.to_bucket,'')) like 'BATCH%'
        then v_new_location else a.to_location_code end,
      location_code=case
        when a.location_code=v_old_location
         and (upper(coalesce(a.from_bucket,'')) like 'BATCH%' or upper(coalesce(a.to_bucket,'')) like 'BATCH%')
        then v_new_location else a.location_code end,
      location_name_snapshot=case
        when a.location_code=v_old_location
         and (upper(coalesce(a.from_bucket,'')) like 'BATCH%' or upper(coalesce(a.to_bucket,'')) like 'BATCH%')
        then v_new_location_name else a.location_name_snapshot end,
      source_name=case
        when upper(coalesce(a.source_entity_type,''))='BATCH' then v_salesman_name
        else a.source_name end
  where a.batch_id=v_batch_id;

  v_after:=jsonb_build_object(
    'salesmanStaffId',v_salesman_id,
    'salesmanName',v_salesman_name,
    'driverStaffId',v_driver_id,
    'driverName',v_driver_name,
    'driver2StaffId',coalesce(v_driver2_id,''),
    'driver2Name',coalesce(v_driver2_name,''),
    'locationCode',v_new_location,
    'locationName',v_new_location_name
  );

  insert into public.stock_batch_edit_audit(
    request_id,batch_id,reason,
    edited_by_user_id,edited_by_staff_id,edited_by_name,
    before_payload,after_payload
  ) values(
    v_request_id,v_batch_id,v_reason,
    v_editor_user,v_editor_staff_id,v_editor_name,
    v_before,v_after
  )
  returning edit_id into v_audit_id;

  v_revision:=public.bb_stock_touch_revision_internal();

  return jsonb_build_object(
    'success',true,'version','BATCH-HEADER-EDIT-V1',
    'batchId',v_batch_id,'editId',v_audit_id,
    'requestId',v_request_id,'revision',v_revision,
    'salesmanName',v_salesman_name,
    'driverName',v_driver_name,
    'driver2Name',coalesce(v_driver2_name,''),
    'locationCode',v_new_location,
    'locationName',v_new_location_name
  );
end;
$function$
