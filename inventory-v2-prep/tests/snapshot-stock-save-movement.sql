CREATE OR REPLACE FUNCTION public.bb_stock_save_movement(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_type text:=upper(trim(coalesce(p_payload->>'movementType','')));
  v_damage text:=upper(trim(coalesce(p_payload->>'damageSource','WAREHOUSE')));
  v_stock_source text:=upper(trim(coalesce(p_payload->>'stockSource','WAREHOUSE')));
begin
  if not public.bb_is_active_user() or not public.bb_stock_keyin_route_access('create') then
    raise exception 'Stock Management create access denied';
  end if;
  if not public.bb_stock_ready_internal() then
    raise exception 'Stock Supabase cutover is not ready yet';
  end if;
  if v_type='PURCHASE' then return public.bb_stock_save_purchase_movement_v1(p_payload); end if;
  if v_type='RECEIVE_FROM_CLIENT' then return public.bb_stock_save_receive_client_internal(p_payload); end if;
  if v_type='CUSTOMER_BORROW' then return public.bb_stock_save_customer_borrow(p_payload); end if;
  if v_type='BATCH_STOCK' then return public.bb_stock_issue_batch_with_selling_window_v1(p_payload); end if;
  if v_type='BACK_SALE' then return public.bb_stock_save_batch_reference_internal(p_payload,'BACK_SALE'); end if;
  if v_type='CUSTOMER_BORROW_CLEAR' then return public.bb_stock_clear_customer_borrow(p_payload); end if;
  if v_type='STAFF_ALLOWANCE' then return public.bb_stock_save_warehouse_out_internal(p_payload,'STAFF_ALLOWANCE'); end if;
  if v_type='STOCK_DAMAGE' and v_damage='WAREHOUSE' then
    if exists (select 1 from jsonb_array_elements(coalesce(p_payload->'items','[]'::jsonb)) x where x ? 'purchasedQty' or x ? 'zeroCostQty') then
      return public.bb_stock_save_warehouse_damage_sources_v1(p_payload);
    end if;
    return public.bb_stock_save_warehouse_out_internal(p_payload,'STOCK_DAMAGE');
  end if;
  if v_type='STOCK_DAMAGE' and v_damage='BATCH' then return public.bb_stock_receive_reported_batch_damage(p_payload); end if;
  if v_type='DAMAGE_CLEAR' then return public.bb_stock_clear_damaged_v2(p_payload); end if;
  if v_type='DAMAGE_EXCHANGE_RECEIVE' then return public.bb_stock_receive_damage_exchange(p_payload); end if;
  raise exception 'Stock movement % is not migrated yet',coalesce(nullif(v_type,''),'UNKNOWN');
end;
$function$
