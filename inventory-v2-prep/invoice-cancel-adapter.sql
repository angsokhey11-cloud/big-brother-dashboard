-- Candidate only: complete canonical inverse before existing cancellation
-- archives invoice lines and drops sales_stock_sync, which deferred bridge
-- could no longer use to resolve original sale identity.
begin;
create function bb_inventory_v2.flush_invoice_cancellation(p_invoice text,p_movement text)
returns void language plpgsql security invoker set search_path='' as $$
declare a public.stock_activity%rowtype; n integer:=0; k text;
begin
 if not (select enabled from bb_inventory_v2.control where singleton) then return;end if;
 if auth.uid() is null or not public.bb_is_active_user() or nullif(p_invoice,'') is null or nullif(p_movement,'') is null
   or not exists(select 1 from public.sales_stock_sync where invoice_id=p_invoice) then raise exception 'Invalid cancellation posting identity';end if;
 -- Preserve consistent locking of multi-SKU cancellation.
 for k in select distinct product_code from public.stock_activity where movement_id=p_movement order by product_code loop
  perform pg_advisory_xact_lock(hashtextextended('bb-inv2-sku:'||k,0));
 end loop;
 for a in select * from public.stock_activity where movement_id=p_movement order by product_code,transaction_id
 loop
  if a.movement_type is distinct from 'INVOICE_CANCELLATION' or a.reference_no is distinct from p_invoice
   or split_part(a.client_request_id,':',2) is distinct from p_invoice then raise exception 'Unexpected cancellation movement';end if;
  perform bb_inventory_v2.process_legacy(a,auth.uid());
  n:=n+1;
 end loop;
 if n=0 then raise exception 'No cancellation inverse to post';end if;
end $$;
revoke execute on function bb_inventory_v2.flush_invoice_cancellation(text,text) from public,anon,authenticated;
commit;
