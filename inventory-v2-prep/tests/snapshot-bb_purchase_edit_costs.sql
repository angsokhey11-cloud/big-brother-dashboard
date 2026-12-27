CREATE OR REPLACE FUNCTION public.bb_purchase_edit_costs(p_purchase_id text, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_running numeric:=0; v_prior numeric:=0; v_base numeric; v_delta numeric:=0; v_id text:=trim(p_purchase_id); v_p public.purchases%rowtype; v_item jsonb; v_old public.purchase_items%rowtype; v_items jsonb:=p_payload->'items'; v_price numeric; v_amount numeric; v_sub numeric:=0; v_discount numeric; v_grand numeric; v_line_discount numeric; v_cost numeric; v_unit numeric; v_paid numeric; v_payable numeric; v_count integer:=0; v_invoice_no text; v_purchaser text; v_purchaser_name text;
begin
 if not public.bb_is_admin() then raise exception 'Admin only'; end if;
 perform pg_advisory_xact_lock(hashtext('BB_PURCHASE_EDIT_'||lower(v_id)));
 select * into v_p from public.purchases where purchase_id=v_id for update;
 if not found or upper(coalesce(v_p.status,'')) in ('CANCELLED','CANCELED','VOID') then raise exception 'Invalid Purchase'; end if;
 if v_p.purchase_fx is not null then raise exception 'Currency costs cannot be changed by the USD editor'; end if;
 if jsonb_typeof(v_items)<>'array' or jsonb_array_length(v_items)=0 or jsonb_array_length(v_items)<>(select count(*) from public.purchase_items where purchase_id=v_id) then raise exception 'All existing items must be supplied'; end if;
 for v_item in select value from jsonb_array_elements(v_items) loop
   select * into v_old from public.purchase_items where purchase_id=v_id and purchase_item_id=v_item->>'purchaseItemId' for update;
   if not found then raise exception 'Invalid item ID'; end if;
   if (select count(*) from jsonb_array_elements(v_items) x where x->>'purchaseItemId'=v_old.purchase_item_id)<>1 then raise exception 'Duplicate item ID'; end if;
   v_price:=round((v_item->>'unitPrice')::numeric,4);
   if v_price<=0 then raise exception 'Price must be positive'; end if;
   v_sub:=v_sub+round(v_old.qty*v_price,6);
 end loop;
 v_base:=v_sub; v_sub:=round(v_sub,2); v_discount:=round((p_payload->>'discount')::numeric,2);
 if v_discount<0 or v_discount>v_sub then raise exception 'Invalid discount'; end if;
 v_grand:=round(v_sub-v_discount,2); v_grand:=v_grand+v_p.rounding_adjustment; v_paid:=coalesce(v_p.amount_paid,0);
 if v_grand+0.000001<v_paid then raise exception 'Grand Total cannot be below already paid amount'; end if;
 v_payable:=round(v_grand-v_paid,2);
 for v_item in select value from jsonb_array_elements(v_items) loop
   select * into v_old from public.purchase_items where purchase_id=v_id and purchase_item_id=v_item->>'purchaseItemId';
   v_price:=round((v_item->>'unitPrice')::numeric,4); v_amount:=round(v_old.qty*v_price,6);
   v_line_discount:=case when v_sub>0 then round(v_discount*v_amount/v_sub,6) else 0 end;
   v_cost:=greatest(v_amount-v_line_discount,0);
      if v_p.original_calculated_total is not null then
        if v_base <= 0 or v_grand <= 0 then raise exception 'Invalid reconciled purchase amount'; end if;
        v_running:=v_running+v_amount;
        v_cost:=round(v_grand*v_running/v_base,6)-v_prior;
        v_prior:=v_prior+v_cost;
      end if;

   v_unit:=round(v_cost/nullif(v_old.qty+coalesce(v_old.promotion_qty,0),0),6);
   update public.purchase_items set unit_price=v_price,amount=v_amount,allocated_discount=v_line_discount,inventory_cost_amount=v_cost,effective_unit_cost=v_unit where purchase_item_id=v_old.purchase_item_id;
   update public.stock_activity set unit_cost=v_unit,line_value=round(qty*v_unit,6) where purchase_item_id=v_old.purchase_item_id and upper(coalesce(movement_type,''))='PURCHASE';
 end loop;
 v_invoice_no:=trim(coalesce(p_payload->>'clientInvoiceNumber',v_p.client_invoice_number,''));
 if v_invoice_no='' then raise exception 'Client Invoice Number required'; end if;
 v_purchaser:=nullif(trim(coalesce(p_payload->>'purchaserStaffId',v_p.purchaser_staff_id,'')),'');
 if v_purchaser is not null then select staff_name into v_purchaser_name from public.staff where staff_id=v_purchaser; if not found then raise exception 'Purchaser not found'; end if; else v_purchaser_name:=v_p.purchaser_name_snapshot; end if;
 update public.purchases set purchase_date=coalesce(nullif(p_payload->>'purchaseDate','')::date,v_p.purchase_date),client_invoice_number=v_invoice_no,purchaser_staff_id=v_purchaser,purchaser_name_snapshot=v_purchaser_name,payment_term=coalesce(nullif(trim(coalesce(p_payload->>'paymentTerm','')),''),v_p.payment_term),note=nullif(trim(coalesce(p_payload->>'note',v_p.note,'')),''),subtotal=v_sub,discount=v_discount,grand_total=v_grand,payable=v_payable,payment_status=case when v_payable<=0.000001 then 'Paid' when v_paid>0 then 'Partially Paid' else 'Unpaid' end where purchase_id=v_id;
 return jsonb_build_object('saved',true,'message','Price and discount corrected; monthly COGS will use updated purchase receipt valuation','subtotal',v_sub,'grandTotal',v_grand,'payable',v_payable);
end $function$
