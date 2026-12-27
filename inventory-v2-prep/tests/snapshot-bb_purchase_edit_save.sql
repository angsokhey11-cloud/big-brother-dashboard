CREATE OR REPLACE FUNCTION public.bb_purchase_edit_save(p_purchase_id text, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_running numeric:=0; v_prior numeric:=0; v_base numeric; v_delta numeric:=0;
  v_id text:=trim(coalesce(p_purchase_id,''));
  v_purchase public.purchases%rowtype;
  v_edit_lines boolean:=coalesce((p_payload->>'editLines')::boolean,false);
  v_any_received boolean:=false;
  v_quantity_edit boolean:=coalesce(p_payload->>'quantityEditVersion'='1',false) and coalesce(p_payload->>'currencyVersion'='1',false) and v_edit_lines;
  v_received numeric;
  v_existing_id text;
  v_max_line integer;
  v_purchase_date date;
  v_invoice_no text;
  v_purchaser_id text;
  v_purchaser_name text;
  v_payment_term text;
  v_note text;
  v_items jsonb:=coalesce(p_payload->'items','[]'::jsonb);
  v_item jsonb;
  v_code text;
  v_name text;
  v_unit text;
  v_qty numeric;
  v_promo numeric;
  v_price numeric;
  v_amount numeric;
  v_subtotal numeric:=0;
  v_discount numeric:=0;
  v_grand numeric:=0;
  v_paid numeric:=0;
  v_payable numeric:=0;
  v_status text;
  v_line integer:=0;
  v_item_id text;
  v_total_inventory_qty numeric;
  v_line_discount numeric;
  v_inventory_cost numeric;
  v_effective_cost numeric;
begin
  if not public.bb_is_admin() then
    raise exception 'Only Admin can edit Purchase invoices';
  end if;

  -- Same lock order as stock receiving: block racing receipts before reading received quantities.
  perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));
  perform pg_advisory_xact_lock(hashtext('BB_STOCK_PURCHASE_'||lower(v_id)));
  perform pg_advisory_xact_lock(hashtext('BB_PURCHASE_EDIT_'||lower(v_id)));

  select * into v_purchase
  from public.purchases
  where purchase_id=v_id
  for update;

  if not found then
    raise exception 'Purchase ID was not found';
  end if;

  if upper(coalesce(v_purchase.status,'')) in ('CANCELLED','CANCELED','VOID') then
    raise exception 'Cancelled/Void Purchase cannot be edited';
  end if;

  select exists(
    select 1
    from public.purchase_items pi
    where pi.purchase_id=v_id
      and (
        coalesce((
          select b.received_qty
          from public.stock_purchase_receipt_baseline b
          where b.purchase_item_id=pi.purchase_item_id
        ),0)
        +
        coalesce((
          select sum(a.qty)
          from public.stock_activity a
          where upper(coalesce(a.movement_type,''))='PURCHASE'
            and a.purchase_item_id=pi.purchase_item_id
        ),0)
      ) > 0.000001
  ) into v_any_received;

  if v_edit_lines and v_any_received and not v_quantity_edit then
    raise exception 'Product/QTY/Price edits are locked because Stock has already been received for this Purchase';
  end if;

  v_purchase_date:=coalesce(nullif(p_payload->>'purchaseDate','')::date,v_purchase.purchase_date);
  v_invoice_no:=trim(coalesce(p_payload->>'clientInvoiceNumber',v_purchase.client_invoice_number,''));
  if v_invoice_no='' then raise exception 'Client Invoice Number is required'; end if;

  v_purchaser_id:=nullif(trim(coalesce(p_payload->>'purchaserStaffId',v_purchase.purchaser_staff_id,'')),'');
  if v_purchaser_id is not null then
    select s.staff_name into v_purchaser_name
    from public.staff s
    where s.staff_id=v_purchaser_id;
    if not found then raise exception 'Purchaser Staff ID was not found'; end if;
  else
    v_purchaser_name:=coalesce(v_purchase.purchaser_name_snapshot,'');
  end if;

  v_payment_term:=coalesce(nullif(trim(coalesce(p_payload->>'paymentTerm','')),''),v_purchase.payment_term,'');
  v_note:=nullif(trim(coalesce(p_payload->>'note',coalesce(v_purchase.note,''))),'');
  v_paid:=coalesce(v_purchase.amount_paid,0);

  if p_payload->>'currencyVersion'='1' then
    declare
      f jsonb:=v_purchase.purchase_fx; oldrow public.purchase_items%rowtype;
      u numeric:=0; k numeric:=0; ur numeric:=0; kr numeric:=0; prior numeric;
      du numeric:=coalesce((p_payload->>'discount')::numeric,0); dk numeric:=coalesce((p_payload->>'discountKHR')::numeric,0);
      au numeric:=coalesce((f->>'usdAdjustment')::numeric,v_purchase.rounding_adjustment,0);
      ak numeric:=coalesce((f->>'khrAdjustment')::numeric,0);
      pu numeric:=coalesce((f->>'usd')::numeric-v_purchase.due_usd,v_purchase.amount_paid);
      pk numeric:=coalesce((f->>'khr')::numeric-v_purchase.due_khr,0);
      ut numeric; kt numeric; rate numeric:=nullif(p_payload->>'purchaseRate','')::numeric;
      cur text; native numeric; prev_ids text[]:='{}'; keep_fx boolean;
    begin
      if (p_payload->>'editStamp') is distinct from v_purchase.updated_at::text then raise exception 'Purchase changed. Reopen it before editing.'; end if;
      if jsonb_typeof(v_items)<>'array' or jsonb_array_length(v_items)=0 then raise exception 'Purchase items required'; end if;
      if not v_edit_lines and jsonb_array_length(v_items)<>(select count(*) from public.purchase_items where purchase_id=v_id) then raise exception 'All received lines required'; end if;
      for v_item in select value from jsonb_array_elements(v_items) loop
        v_code:=v_item->>'productCode'; v_qty:=(v_item->>'qty')::numeric; v_promo:=coalesce((v_item->>'promotionQty')::numeric,0);
        v_price:=(v_item->>'unitPrice')::numeric; cur:=v_item->>'currency';
        if coalesce(cur,'') not in ('USD','KHR') or coalesce(v_qty,0)<=0 or coalesce(v_price,0)<=0 or v_promo<0
          or not (v_qty<1e14 and v_price<1e14 and v_promo<1e14) or v_price<>round(v_price,4) or v_qty<>round(v_qty,4) then raise exception 'Invalid purchase line'; end if;
        if v_quantity_edit then
          v_existing_id:=nullif(v_item->>'purchaseItemId','');
          if v_existing_id is not null then
            select * into oldrow from public.purchase_items where purchase_id=v_id and purchase_item_id=v_existing_id for update;
            if not found or v_existing_id=any(prev_ids) then raise exception 'Invalid or duplicate purchase item'; end if;
            prev_ids:=array_append(prev_ids,v_existing_id);
            v_received:=coalesce((select b.received_qty from public.stock_purchase_receipt_baseline b where b.purchase_item_id=oldrow.purchase_item_id),0)+coalesce((select sum(a.qty) from public.stock_activity a where upper(coalesce(a.movement_type,''))='PURCHASE' and a.purchase_item_id=oldrow.purchase_item_id),0);
            if v_received>0 and (oldrow.product_code is distinct from v_code or v_qty+v_promo<v_received) then raise exception '%: total quantity cannot be below % received or change the received product',oldrow.product_name_snapshot,v_received; end if;
          end if;
          if v_existing_id is null or oldrow.product_code is distinct from v_code then
            if not exists(select 1 from public.client_products cp join public.products p using(product_code) where cp.client_id=v_purchase.client_id and cp.product_code=v_code and cp.active and p.active) then raise exception 'Invalid supplier product'; end if;
          end if;
        elsif not v_edit_lines then
          select * into oldrow from public.purchase_items where purchase_id=v_id and purchase_item_id=v_item->>'purchaseItemId' for update;
          if not found or oldrow.purchase_item_id=any(prev_ids) or oldrow.product_code is distinct from v_code or oldrow.qty<>v_qty or coalesce(oldrow.promotion_qty,0)<>v_promo then raise exception 'Received products and quantities are locked';end if;
          prev_ids:=array_append(prev_ids,oldrow.purchase_item_id);
        elsif not exists(select 1 from public.client_products cp join public.products p using(product_code) where cp.client_id=v_purchase.client_id and cp.product_code=v_code and cp.active and p.active) then raise exception 'Invalid supplier product'; end if;
        if cur='KHR' then k:=k+v_qty*v_price; else u:=u+v_qty*v_price; end if;
      end loop;
      if k>0 and (rate is null or rate<=0 or rate>=1e12) then raise exception 'Enter KHR per USD'; end if;
      if k=0 then rate:=1;end if;
      if du<0 or dk<0 or du<>round(du,2) or dk<>round(dk) or du>round(u,2) or dk>round(k) then raise exception 'Invalid discount'; end if;
      if (k=0 and ak<>0) or (u=0 and au<>0) then raise exception 'Cannot remove a currency with a saved reconciliation';end if;
      ut:=round(u,2)-du+au; kt:=round(k)-dk+ak;
      if ut<pu or kt<pk or (k>0 and round(kt/rate,2)<=0) or (kt>pk and round((kt-pk)/rate,2)<=0) then raise exception 'Check totals against payments in each currency and USD precision';end if;
      v_grand:=ut+round(kt/rate,2); v_payable:=ut-pu+round((kt-pk)/rate,2); v_paid:=v_grand-v_payable;
      keep_fx:=k>0;
      if v_quantity_edit then
        for oldrow in select * from public.purchase_items where purchase_id=v_id and not (purchase_item_id=any(prev_ids)) for update loop
          v_received:=coalesce((select b.received_qty from public.stock_purchase_receipt_baseline b where b.purchase_item_id=oldrow.purchase_item_id),0)+coalesce((select sum(a.qty) from public.stock_activity a where upper(coalesce(a.movement_type,''))='PURCHASE' and a.purchase_item_id=oldrow.purchase_item_id),0);
          if v_received>0 then raise exception '%: cannot remove a received product',oldrow.product_name_snapshot; end if;
          delete from public.purchase_items where purchase_item_id=oldrow.purchase_item_id;
        end loop;
        select coalesce(max(line_no),0) into v_max_line from public.purchase_items where purchase_id=v_id;
      elsif v_edit_lines then delete from public.purchase_items where purchase_id=v_id;end if;
      for v_item in select value from jsonb_array_elements(v_items) loop
        v_line:=v_line+1;v_code:=v_item->>'productCode';v_qty:=(v_item->>'qty')::numeric;v_promo:=coalesce((v_item->>'promotionQty')::numeric,0);
        native:=(v_item->>'unitPrice')::numeric;cur:=v_item->>'currency';v_amount:=v_qty*native;v_price:=native;
        if cur='KHR' then
          prior:=kr;kr:=kr+v_amount;
          v_inventory_cost:=round(round(kt/rate,2)*kr/k,6)-round(round(kt/rate,2)*prior/k,6);
          v_line_discount:=round(dk/rate*v_amount/k,6);
          v_price:=native/rate;v_amount:=v_amount/rate;
        else
          prior:=ur;ur:=ur+v_amount;
          v_inventory_cost:=round(ut*ur/u,6)-round(ut*prior/u,6);
          v_line_discount:=round(du*v_amount/u,6);
        end if;
        v_effective_cost:=round(v_inventory_cost/(v_qty+v_promo),6);
        if v_quantity_edit and nullif(v_item->>'purchaseItemId','') is not null then
          v_item_id:=v_item->>'purchaseItemId';
          select * into oldrow from public.purchase_items where purchase_id=v_id and purchase_item_id=v_item_id;
          if oldrow.product_code is distinct from v_code then
            select product_name,unit into v_name,v_unit from public.products where product_code=v_code;
            update public.purchase_items set product_code=v_code,product_name_snapshot=v_name,unit_snapshot=coalesce(v_unit,'') where purchase_item_id=v_item_id;
          end if;
          update public.purchase_items set qty=v_qty,promotion_qty=v_promo,source_currency=cur,source_price=native,unit_price=v_price,amount=v_amount,allocated_discount=v_line_discount,inventory_cost_amount=v_inventory_cost,effective_unit_cost=v_effective_cost where purchase_id=v_id and purchase_item_id=v_item_id;
          update public.stock_activity set unit_cost=v_effective_cost,line_value=round(qty*v_effective_cost,6) where purchase_item_id=v_item_id and upper(movement_type)='PURCHASE';
        elsif v_edit_lines then
          if v_quantity_edit then v_max_line:=v_max_line+1; end if;
          select product_name,unit into v_name,v_unit from public.products where product_code=v_code;
          v_item_id:=public.bb_next_prefixed_id('public.purchase_items'::regclass,'purchase_item_id','PIT',7);
          insert into public.purchase_items(purchase_item_id,purchase_id,line_no,client_id,product_code,product_name_snapshot,qty,promotion_qty,unit_snapshot,unit_price,amount,allocated_discount,inventory_cost_amount,effective_unit_cost,source_currency,source_price)
          values(v_item_id,v_id,case when v_quantity_edit then v_max_line else v_line end,v_purchase.client_id,v_code,v_name,v_qty,v_promo,coalesce(v_unit,''),v_price,v_amount,v_line_discount,v_inventory_cost,v_effective_cost,cur,native);
        else
          v_item_id:=v_item->>'purchaseItemId';
          update public.purchase_items set source_currency=cur,source_price=native,unit_price=v_price,amount=v_amount,allocated_discount=v_line_discount,inventory_cost_amount=v_inventory_cost,effective_unit_cost=v_effective_cost where purchase_id=v_id and purchase_item_id=v_item_id;
          update public.stock_activity set unit_cost=v_effective_cost,line_value=round(qty*v_effective_cost,6) where purchase_item_id=v_item_id and upper(movement_type)='PURCHASE';
        end if;
      end loop;
      v_subtotal:=round(u,2)+round(k/rate,2);v_discount:=du+round(dk/rate,2);
      update public.purchases set purchase_date=v_purchase_date,client_invoice_number=v_invoice_no,purchaser_staff_id=v_purchaser_id,purchaser_name_snapshot=v_purchaser_name,payment_term=v_payment_term,note=v_note,
        subtotal=v_subtotal,discount=v_discount,grand_total=v_grand,amount_paid=v_paid,payable=v_payable,
        payment_status=case when v_payable=0 then 'Paid' when pu+pk>0 then 'Partially Paid' else 'Unpaid' end,
        rounding_adjustment=v_grand-v_subtotal+v_discount,
        purchase_fx=case when keep_fx then jsonb_build_object('rate',rate,'usd',ut,'khr',kt,'usdSubtotal',round(u,2),'khrSubtotal',round(k),'usdDiscount',du,'khrDiscount',dk,'usdAdjustment',au,'khrAdjustment',ak,'reason',coalesce(f->>'reason',v_purchase.adjustment_reason)) end,
        due_usd=case when keep_fx then ut-pu end,due_khr=case when keep_fx then kt-pk end
      where purchase_id=v_id;
      return jsonb_build_object('saved',true,'message','Purchase balances and inventory costs updated.','grandTotal',v_grand,'payable',v_payable);
    end;
  end if;
  if v_edit_lines and v_purchase.purchase_fx is not null then raise exception 'Currency purchase lines cannot be changed by the USD editor'; end if;
  if v_edit_lines then
    if jsonb_typeof(v_items)<>'array' or jsonb_array_length(v_items)=0 then
      raise exception 'At least one Purchase item is required';
    end if;

    -- First pass: validate and calculate supplier subtotal.
    for v_item in select value from jsonb_array_elements(v_items)
    loop
      v_code:=trim(coalesce(v_item->>'productCode',''));
      v_qty:=greatest(coalesce(nullif(v_item->>'qty','')::numeric,0),0);
      v_promo:=greatest(coalesce(nullif(v_item->>'promotionQty','')::numeric,0),0);
      v_price:=greatest(coalesce(nullif(v_item->>'unitPrice','')::numeric,0),0);

      if v_code='' then raise exception 'Product Code is required'; end if;
      if v_qty<=0 then raise exception '%: Purchase Qty must be greater than 0',v_code; end if;
      if v_price<=0 then raise exception '%: Supplier Unit Price must be greater than 0',v_code; end if;

      if not exists(
        select 1
        from public.client_products cp
        join public.products p on p.product_code=cp.product_code and p.active=true
        where cp.client_id=v_purchase.client_id
          and cp.product_code=v_code
          and cp.active=true
      ) then
        raise exception 'Product % is not active for this Client',v_code;
      end if;

      v_subtotal:=v_subtotal+(v_qty*v_price);
      v_line:=v_line+1;
    end loop;

    if v_line=0 then raise exception 'Purchase items are empty'; end if;

    v_discount:=greatest(coalesce(nullif(p_payload->>'discount','')::numeric,0),0);
    v_discount:=least(v_discount,v_subtotal);
    v_grand:=greatest(v_subtotal-v_discount,0);
    if v_purchase.original_calculated_total is not null then
      v_grand:=round(v_grand,2)+v_purchase.rounding_adjustment;
    end if;

    if v_grand + 0.000001 < v_paid then
      raise exception 'Edited Grand Total % cannot be lower than Amount Already Paid %',v_grand,v_paid;
    end if;

    v_payable:=greatest(v_grand-v_paid,0);
    v_status:=case
      when v_paid>=v_grand-0.000001 then 'Paid'
      when v_paid>0 then 'Partially Paid'
      else 'Unpaid'
    end;

    delete from public.purchase_items
    where purchase_id=v_id;

    v_line:=0;
    for v_item in select value from jsonb_array_elements(v_items)
    loop
      v_line:=v_line+1;
      v_code:=trim(coalesce(v_item->>'productCode',''));
      v_qty:=greatest(coalesce(nullif(v_item->>'qty','')::numeric,0),0);
      v_promo:=greatest(coalesce(nullif(v_item->>'promotionQty','')::numeric,0),0);
      v_price:=round(greatest(coalesce(nullif(v_item->>'unitPrice','')::numeric,0),0),4);

      select p.product_name,coalesce(p.unit,'')
      into v_name,v_unit
      from public.products p
      where p.product_code=v_code and p.active=true;

      v_amount:=v_qty*v_price;
      v_line_discount:=case
        when v_subtotal>0 then round(v_discount*(v_amount/v_subtotal),6)
        else 0
      end;
      v_inventory_cost:=greatest(v_amount-v_line_discount,0);
      if v_purchase.original_calculated_total is not null then
        if v_subtotal <= 0 or v_grand <= 0 then raise exception 'Invalid reconciled purchase amount'; end if;
        v_running:=v_running+v_amount;
        v_inventory_cost:=round(v_grand*v_running/v_subtotal,6)-v_prior;
        v_prior:=v_prior+v_inventory_cost;
      end if;

      v_total_inventory_qty:=v_qty+v_promo;
      v_effective_cost:=case
        when v_total_inventory_qty>0 then round(v_inventory_cost/v_total_inventory_qty,6)
        else 0
      end;

      v_item_id:=public.bb_next_prefixed_id(
        'public.purchase_items'::regclass,
        'purchase_item_id',
        'PIT',
        7
      );

      insert into public.purchase_items(
        purchase_item_id,purchase_id,line_no,client_id,
        product_code,product_name_snapshot,
        qty,promotion_qty,unit_snapshot,unit_price,amount,
        allocated_discount,inventory_cost_amount,effective_unit_cost
      ) values(
        v_item_id,v_id,v_line,v_purchase.client_id,
        v_code,v_name,
        v_qty,v_promo,v_unit,v_price,v_amount,
        v_line_discount,v_inventory_cost,v_effective_cost
      );
    end loop;

    update public.purchases
    set purchase_date=v_purchase_date,
        client_invoice_number=v_invoice_no,
        purchaser_staff_id=v_purchaser_id,
        purchaser_name_snapshot=v_purchaser_name,
        payment_term=v_payment_term,
        note=v_note,
        subtotal=round(v_subtotal,2),
        discount=round(v_discount,2),
        grand_total=round(v_grand,2),
        payable=round(v_payable,2),
        payment_status=v_status
    where purchase_id=v_id;
  else
    update public.purchases
    set purchase_date=v_purchase_date,
        client_invoice_number=v_invoice_no,
        purchaser_staff_id=v_purchaser_id,
        purchaser_name_snapshot=v_purchaser_name,
        payment_term=v_payment_term,
        note=v_note
    where purchase_id=v_id;
  end if;

  return public.bb_purchase_edit_prepare(v_id)
    || jsonb_build_object(
      'saved',true,
      'message',case
        when v_edit_lines then 'Purchase invoice and items updated successfully.'
        else 'Purchase invoice header updated successfully.'
      end,
      'revision',public.bb_purchase_revision_core_access_v1()
    );
end;
$function$
