-- Exact catalog patches. Install after purchase-correction.sql.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_purchase_edit_costs(text,jsonb)'::regprocedure); p text;
begin
 if md5(d)<>'215c4b51af1fc09f38f1a56175384e6e' then raise exception 'Purchase cost source changed';end if;
 p:=d;
 d:=replace(d,$old$ perform pg_advisory_xact_lock(hashtext('BB_PURCHASE_EDIT_'||lower(v_id)));$old$,$new$ perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
 perform pg_advisory_xact_lock(hashtext('BB_STOCK_PURCHASE_'||lower(v_id)));
 perform pg_advisory_xact_lock(hashtext('BB_PURCHASE_EDIT_'||lower(v_id)));$new$);
 if d=p then raise exception 'Purchase correction lock anchor missing';end if;
 p:=d;
 d:=replace(d,$old$ if v_p.purchase_fx is not null then$old$,$new$ if (select enabled from bb_inventory_v2.control where singleton)
  and coalesce(nullif(p_payload->>'purchaseDate','')::date,v_p.purchase_date) is distinct from v_p.purchase_date
  and exists(select 1 from public.purchase_items pi where pi.purchase_id=v_id and
    (exists(select 1 from public.stock_activity a where a.purchase_item_id=pi.purchase_item_id and upper(a.movement_type)='PURCHASE')
    or exists(select 1 from public.stock_purchase_receipt_baseline b where b.purchase_item_id=pi.purchase_item_id and b.received_qty>0)))
 then raise exception 'Received purchase date requires an audited period correction';end if;
 if v_p.purchase_fx is not null then$new$);
 if d=p then raise exception 'Purchase period protection anchor missing';end if;
 p:=d;
 d:=replace(d,$old$   update public.purchase_items set unit_price=v_price,$old$,$new$   perform bb_inventory_v2.correct_purchase_item(v_old.purchase_item_id,v_unit);
   update public.purchase_items set unit_price=v_price,$new$);
 if d=p then raise exception 'Purchase correction anchor missing';end if;
 p:=d;
 d:=replace(d,$old$   update public.stock_activity set unit_cost=v_unit,line_value=round(qty*v_unit,6) where purchase_item_id=v_old.purchase_item_id and upper(coalesce(movement_type,''))='PURCHASE';$old$,$new$   if not (select enabled from bb_inventory_v2.control where singleton) then
     update public.stock_activity set unit_cost=v_unit,line_value=round(qty*v_unit,6) where purchase_item_id=v_old.purchase_item_id and upper(coalesce(movement_type,''))='PURCHASE';
   end if;$new$);
 if d=p then raise exception 'Purchase stock rewrite anchor missing';end if;
 d:=replace(d,$old$'Price and discount corrected; monthly COGS will use updated purchase receipt valuation'$old$,$new$case when (select enabled from bb_inventory_v2.control where singleton) then 'Purchase corrected; inventory and Purchase Cost Variance posted without changing historical COGS' else 'Price and discount corrected; monthly COGS will use updated purchase receipt valuation' end$new$);
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_purchase_edit_save(text,jsonb)'::regprocedure); p text;
begin
 if md5(d)<>'3aeb478b7fd7d4387504001dc865e48f' then raise exception 'Purchase edit source changed';end if;
 p:=d;
 d:=replace(d,$old$  v_purchase_date:=coalesce(nullif(p_payload->>'purchaseDate','')::date,v_purchase.purchase_date);$old$,$new$  v_purchase_date:=coalesce(nullif(p_payload->>'purchaseDate','')::date,v_purchase.purchase_date);
  if (select enabled from bb_inventory_v2.control where singleton) and v_any_received
    and v_purchase_date is distinct from v_purchase.purchase_date then
   raise exception 'Received purchase date requires an audited period correction';
  end if;$new$);
 if d=p then raise exception 'Purchase period protection anchor missing';end if;
 p:=d;
 d:=replace(d,$old$          update public.purchase_items set qty=v_qty,promotion_qty=v_promo,source_currency=cur,$old$,$new$          perform bb_inventory_v2.correct_purchase_item(v_item_id,v_effective_cost);
          update public.purchase_items set qty=v_qty,promotion_qty=v_promo,source_currency=cur,$new$);
 if d=p then raise exception 'Purchase quantity edit anchor missing';end if;
 p:=d;
 d:=replace(d,$old$          update public.purchase_items set source_currency=cur,source_price=native,$old$,$new$          perform bb_inventory_v2.correct_purchase_item(v_item_id,v_effective_cost);
          update public.purchase_items set source_currency=cur,source_price=native,$new$);
 if d=p then raise exception 'Purchase price edit anchor missing';end if;
 p:=d;
 d:=replace(d,$old$          update public.stock_activity set unit_cost=v_effective_cost,line_value=round(qty*v_effective_cost,6) where purchase_item_id=v_item_id and upper(movement_type)='PURCHASE';$old$,$new$          if not (select enabled from bb_inventory_v2.control where singleton) then
            update public.stock_activity set unit_cost=v_effective_cost,line_value=round(qty*v_effective_cost,6) where purchase_item_id=v_item_id and upper(movement_type)='PURCHASE';
          end if;$new$);
 if d=p then raise exception 'Purchase receipt rewrite anchor missing';end if;
 execute d;
end $patch$;
commit;
