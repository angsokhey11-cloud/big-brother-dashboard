CREATE OR REPLACE FUNCTION public.bb_sales_history_update_invoice_core_access_v1(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_admin_name text;

  v_invoice_id text := trim(coalesce(p_payload->>'invoiceId',''));
  v_new_invoice_no text := trim(coalesce(p_payload->>'invoiceNo',''));
  v_invoice public.invoices%rowtype;
  v_final_invoice public.invoices%rowtype;

  v_items jsonb := coalesce(p_payload->'items','[]'::jsonb);
  v_norm_items jsonb := '[]'::jsonb;
  v_item jsonb;
  v_norm jsonb;
  v_line public.invoice_lines%rowtype;

  v_seen text[] := array[]::text[];
  v_payload_line_count integer := 0;
  v_existing_line_count integer := 0;
  v_next_line_no integer := 0;

  v_line_id text;
  v_qty numeric;
  v_price numeric;
  v_returned_qty numeric;

  v_subtotal numeric := 0;
  v_discount numeric := greatest(coalesce(nullif(p_payload->>'discount','')::numeric,0),0);
  v_requested_paid numeric := greatest(coalesce(nullif(p_payload->>'amountPaid','')::numeric,0),0);
  v_paid numeric := 0;
  v_other_paid numeric := 0;
  v_initial_needed numeric := 0;
  v_effective_total numeric := 0;
  v_grand numeric := 0;
  v_outstanding numeric := 0;
  v_status text;

  v_customer_id text := nullif(trim(coalesce(p_payload->>'customerId','')),'');
  v_customer_name text := trim(coalesce(p_payload->>'customer',''));
  v_staff_id text := nullif(trim(coalesce(p_payload->>'salespersonStaffId','')),'');
  v_staff_name text := trim(coalesce(p_payload->>'salesperson',''));
  v_location_code text := trim(coalesce(p_payload->>'locationCode',''));
  v_invoice_date date;
  v_due_date date;
  v_payment_method text := trim(coalesce(p_payload->>'paymentMethod',''));
  v_currency text := upper(trim(coalesce(p_payload->>'currency','USD')));
  v_exchange_rate numeric := greatest(coalesce(nullif(p_payload->>'exchangeRate','')::numeric,1),0);
  v_bank_payment text := nullif(trim(coalesce(p_payload->>'bankPayment','')),'');
  v_bank_reference text := nullif(trim(coalesce(p_payload->>'bankReference','')),'');
  v_note text := nullif(trim(coalesce(p_payload->>'note','')),'');

  v_count integer;
  v_stock_rebuild boolean := false;
  v_has_returns boolean := false;
  v_has_non_invoice_payments boolean := false;
  v_identity_or_financial_change boolean := false;

  v_stock_movement_id text;
  v_activity record;
  v_batch public.stock_batches%rowtype;
  v_batch_original_status text;
  v_batch_original_closed_at timestamptz;
  v_batch_original_closed_by_staff_id text;
  v_batch_original_closed_by_name text;
  v_batch_pending_after numeric := 0;

  v_entry text;
  v_product_code text;
  v_group_code text;
  v_display_code text;
  v_product_name text;
  v_barcode text;
  v_unit text;
  v_product_note text;
  v_item_type text;
  v_track_stock boolean := true;
  v_line_no integer;
  v_old_alloc jsonb;
  v_new_alloc jsonb;
  v_old_purchased numeric;
  v_old_zero numeric;
  v_old_alloc_total numeric;
  v_new_purchased numeric;
  v_new_zero numeric;

  v_need numeric;
  v_take numeric;
  v_r record;

  v_payment_id text;
  v_payment_method_normalized text;

  v_audit_id text;
  v_old_snapshot jsonb;
begin
  if not public.bb_is_active_user() then
    raise exception 'BIG BROTHER access denied';
  end if;

  if not public.bb_has_module_access('invoice_history','edit')
  then
    raise exception 'Invoice History edit permission is required';
  end if;

  select coalesce(u.email,u.user_id::text)
  into v_admin_name
  from public.app_users u
  where u.user_id=auth.uid()
    and u.active=true
  limit 1;

  if v_invoice_id='' then
    raise exception 'Invoice ID is required for a safe edit';
  end if;

  select *
  into v_invoice
  from public.invoices i
  where i.invoice_id=v_invoice_id
  for update;

  if not found then
    raise exception 'Invoice was not found';
  end if;

  if not public.bb_is_admin() and not public.bb_has_location_access(v_invoice.location_code) then
    raise exception 'Invoice location edit access denied';
  end if;
  v_old_snapshot :=
    jsonb_build_object(
      'invoice',to_jsonb(v_invoice),
      'items',coalesce((
        select jsonb_agg(to_jsonb(il) order by il.line_no)
        from public.invoice_lines il
        where il.invoice_id=v_invoice.invoice_id
      ),'[]'::jsonb)
    );

  if v_new_invoice_no='' then
    raise exception 'Invoice No. is required';
  end if;

  if jsonb_typeof(v_items)<>'array' or jsonb_array_length(v_items)=0 then
    raise exception 'At least one invoice item is required';
  end if;

  v_invoice_date :=
    coalesce(
      nullif(p_payload->>'invoiceDate','')::date,
      v_invoice.invoice_date
    );

  v_due_date :=
    nullif(p_payload->>'dueDate','')::date;

  if v_location_code='' then
    v_location_code:=coalesce(v_invoice.location_code,'');
  end if;

  if not public.bb_is_admin() and not public.bb_has_location_access(v_location_code) then
    raise exception 'Destination location edit access denied';
  end if;
  if v_payment_method='' then
    v_payment_method:=v_invoice.payment_method;
  end if;

  if v_currency not in ('USD','KHR') then
    raise exception 'Currency must be USD or KHR';
  end if;

  if not exists(
    select 1
    from public.locations l
    where l.location_code=v_location_code
      and l.active=true
  ) then
    raise exception 'Location % is not active',v_location_code;
  end if;

  /* ----------------------------------------------------------
     CUSTOMER
     Keep customer_id authoritative so changing Customer updates
     the whole linked invoice flow instead of only the display text.
     ---------------------------------------------------------- */
  if v_customer_id is not null then
    select c.customer_id,c.customer_name
    into v_customer_id,v_customer_name
    from public.customers c
    where c.customer_id=v_customer_id
      and coalesce(c.active,true)=true
    limit 1;

    if not found then
      raise exception 'Selected Customer is not active';
    end if;
  else
    select count(*),min(c.customer_id),min(c.customer_name)
    into v_count,v_customer_id,v_customer_name
    from public.customers c
    where lower(trim(coalesce(c.customer_name,'')))=lower(v_customer_name)
      and coalesce(c.active,true)=true;

    if v_count<>1 then
      raise exception 'Please select one exact Customer from the Customer list';
    end if;
  end if;

  if not public.bb_is_admin() and v_customer_id is distinct from v_invoice.customer_id
     and not public.bb_has_location_access((select c.location_code from public.customers c where c.customer_id=v_customer_id)) then
    raise exception 'Customer location edit access denied';
  end if;
  /* ----------------------------------------------------------
     SALESPERSON
     Batch invoice routing remains protected by the existing Batch guard.
     ---------------------------------------------------------- */
  if v_staff_id is not null then
    select s.staff_id,s.staff_name
    into v_staff_id,v_staff_name
    from public.staff s
    where s.staff_id=v_staff_id
      and lower(coalesce(s.status,'active'))='active'
    limit 1;

    if not found then
      raise exception 'Selected Salesperson is not active';
    end if;
  elsif v_staff_name<>'' then
    select count(*),min(s.staff_id),min(s.staff_name)
    into v_count,v_staff_id,v_staff_name
    from public.staff s
    where lower(trim(s.staff_name))=lower(v_staff_name)
      and lower(coalesce(s.status,'active'))='active';

    if v_count<>1 then
      v_staff_id:=v_invoice.salesperson_staff_id;
      v_staff_name:=v_invoice.salesperson_name_snapshot;
    end if;
  else
    v_staff_id:=v_invoice.salesperson_staff_id;
    v_staff_name:=v_invoice.salesperson_name_snapshot;
  end if;

  /* ----------------------------------------------------------
     NORMALIZE CURRENT LINES.
     Product identity stays fixed in this editor.
     Qty / Price may change.
     ---------------------------------------------------------- */
  select count(*),coalesce(max(il.line_no),0)
  into v_existing_line_count,v_next_line_no
  from public.invoice_lines il
  where il.invoice_id=v_invoice.invoice_id;

  for v_item in
    select value
    from jsonb_array_elements(v_items)
  loop
    v_line_id:=trim(coalesce(v_item->>'lineId',''));

    if v_line_id='' then
      v_entry:=upper(trim(coalesce(v_item->>'entryType','EXACT')));

      if v_entry<>'EXACT' then
        raise exception 'New Invoice History lines currently require an exact Product';
      end if;

      v_product_code:=nullif(trim(coalesce(v_item->>'productCode','')),'');
      if v_product_code is null then
        raise exception 'Product Code is required for a new invoice line';
      end if;

      select
        p.product_name,
        coalesce(p.barcode,''),
        coalesce(p.unit,''),
        upper(coalesce(p.item_type,'PRODUCT')),
        coalesce(p.track_stock,true)
      into
        v_product_name,
        v_barcode,
        v_unit,
        v_item_type,
        v_track_stock
      from public.products p
      where p.product_code=v_product_code
        and p.active=true;

      if not found then
        raise exception 'Product % was not found or is inactive',v_product_code;
      end if;

      if v_track_stock
         and v_invoice.batch_id is not null
         and not exists(
           select 1
           from public.stock_batch_items bi
           where bi.batch_id=v_invoice.batch_id
             and bi.product_code=v_product_code
         )
      then
        raise exception 'Product % is not available in Batch %',v_product_code,v_invoice.batch_id;
      end if;

      v_qty:=greatest(coalesce(nullif(v_item->>'qty','')::numeric,0),0);
      v_price:=greatest(coalesce(nullif(v_item->>'unitPrice','')::numeric,0),0);

      if v_qty<=0 then
        continue;
      end if;

      v_next_line_no:=v_next_line_no+1;
      v_line_id:=
        'LINE-'||
        floor(extract(epoch from clock_timestamp())*1000)::bigint::text||
        '-'||
        substr(md5(random()::text||clock_timestamp()::text),1,6);

      v_stock_rebuild:=true;
      v_payload_line_count:=v_payload_line_count+1;
      v_subtotal:=v_subtotal+(v_qty*v_price);

      v_norm_items :=
        v_norm_items ||
        jsonb_build_array(
          jsonb_build_object(
            'lineId',v_line_id,
            'lineNo',v_next_line_no,
            'entryType','EXACT',
            'productCode',v_product_code,
            'productGroupCode',null,
            'displayProductCode',v_product_code,
            'productName',v_product_name,
            'productBarcode',v_barcode,
            'productNote',nullif(trim(coalesce(v_item->>'productNote','')),''),
            'unit',v_unit,
            'qty',v_qty,
            'unitPrice',v_price,
            'oldQty',0,
            'oldStockAllocation',
              case
                when not v_track_stock then null
                when v_invoice.batch_id is null
                then coalesce(
                  v_item->'stockAllocation',
                  jsonb_build_array(
                    jsonb_build_object('source','PURCHASED','qty',v_qty)
                  )
                )
                else null
              end
          )
        );

      continue;
    end if;

    select *
    into v_line
    from public.invoice_lines il
    where il.invoice_id=v_invoice.invoice_id
      and il.line_id=v_line_id
    for update;

    if not found then
      raise exception 'Invoice line % was not found',v_line_id;
    end if;

    if v_line_id=any(v_seen) then
      raise exception 'Invoice line % is duplicated in the edit payload',v_line_id;
    end if;

    v_seen:=array_append(v_seen,v_line_id);

    v_qty:=greatest(coalesce(nullif(v_item->>'qty','')::numeric,0),0);
    v_price:=greatest(coalesce(nullif(v_item->>'unitPrice','')::numeric,0),0);

    select coalesce(sum(sr.qty),0)
    into v_returned_qty
    from public.sales_returns sr
    where sr.invoice_id=v_invoice.invoice_id
      and sr.line_id=v_line.line_id;

    if v_qty+0.000001<v_returned_qty then
      raise exception
        '% already has % reversed. Corrected Qty cannot be below returned Qty.',
        coalesce(v_line.product_name_snapshot,v_line.display_product_code),
        v_returned_qty;
    end if;

    if abs(v_qty-v_line.qty)>0.000001 then
      v_stock_rebuild:=true;
    end if;

    if v_qty<=0 then
      continue;
    end if;

    v_payload_line_count:=v_payload_line_count+1;
    v_subtotal:=v_subtotal+(v_qty*v_price);

    v_norm_items :=
      v_norm_items ||
      jsonb_build_array(
        jsonb_build_object(
          'lineId',v_line.line_id,
          'lineNo',v_line.line_no,
          'entryType',v_line.entry_type,
          'productCode',v_line.product_code,
          'productGroupCode',v_line.product_group_code,
          'displayProductCode',v_line.display_product_code,
          'productName',coalesce(
            nullif(trim(coalesce(v_item->>'productName','')),''),
            v_line.product_name_snapshot
          ),
          'productBarcode',coalesce(
            nullif(trim(coalesce(v_item->>'productBarcode','')),''),
            v_line.product_barcode_snapshot
          ),
          'productNote',coalesce(
            nullif(trim(coalesce(v_item->>'productNote','')),''),
            v_line.product_note
          ),
          'unit',coalesce(
            nullif(trim(coalesce(v_item->>'unit','')),''),
            v_line.unit_snapshot
          ),
          'qty',v_qty,
          'unitPrice',v_price,
          'oldQty',v_line.qty,
          'oldStockAllocation',v_line.stock_allocation_json
        )
      );
  end loop;

  if v_payload_line_count=0 then
    raise exception 'At least one invoice item with Qty greater than 0 is required';
  end if;

  if v_payload_line_count<>v_existing_line_count then
    v_stock_rebuild:=true;
  end if;

  select exists(
    select 1
    from public.sales_returns sr
    where sr.invoice_id=v_invoice.invoice_id
  )
  into v_has_returns;

  if v_stock_rebuild and v_has_returns then
    raise exception
      'This invoice already has reversal history. Invoice No., Customer, Price and header fields can still be edited, but Qty cannot be changed after a reversal.';
  end if;

  v_discount:=least(v_discount,v_subtotal);
  v_grand:=greatest(v_subtotal-v_discount,0);
  v_effective_total:=greatest(v_grand-coalesce(v_invoice.reversal_amount,0),0);

  /* ----------------------------------------------------------
     Preserve already-collected AR money.
     Only the original Invoice payment can be changed here.
     ---------------------------------------------------------- */
  select exists(
    select 1
    from public.payment_allocations pa
    where pa.invoice_id=v_invoice.invoice_id
  )
  or exists(
    select 1
    from public.payments p
    where p.invoice_id=v_invoice.invoice_id
      and lower(coalesce(p.payment_source,''))<>'invoice'
  )
  into v_has_non_invoice_payments;

  /* Cash + Bank invoices own two original Invoice payment rows.
     Preserve both rows during ordinary history edits instead of
     collapsing them into one payment. */
  if v_invoice.payment_method='Cash + Bank' or v_payment_method='Cash + Bank' then
    if abs(v_grand-v_invoice.grand_total)>0.000001 then
      raise exception 'Cash + Bank invoice total cannot be changed from Invoice History yet. Edit Invoice No., Customer, Date or Note only, or use the split-payment correction flow.';
    end if;
    v_has_non_invoice_payments:=true;
  end if;

  if v_has_non_invoice_payments then
    v_paid:=least(greatest(coalesce(v_invoice.amount_paid,0),0),v_effective_total);
  else
    v_paid:=least(v_requested_paid,v_effective_total);

    if v_payment_method in ('Cash','Bank') then
      v_paid:=v_effective_total;
    elsif v_payment_method='Credit' then
      v_paid:=0;
    end if;
  end if;

  v_outstanding:=greatest(v_effective_total-v_paid,0);

  v_status:=
    case
      when v_grand>0
       and coalesce(v_invoice.reversal_amount,0)>=v_grand-0.000001
        then 'Reversed'
      when v_outstanding<=0.000001
        then 'Paid'
      when v_paid>0.000001
        then 'Processing'
      else 'Unpaid'
    end;

  v_identity_or_financial_change :=
       v_new_invoice_no is distinct from v_invoice.invoice_no
    or v_customer_id is distinct from v_invoice.customer_id
    or v_customer_name is distinct from v_invoice.customer_name_snapshot
    or v_grand is distinct from v_invoice.grand_total
    or v_paid is distinct from v_invoice.amount_paid
    or v_due_date is distinct from v_invoice.due_date
    or v_payment_method is distinct from v_invoice.payment_method;

  /* ----------------------------------------------------------
     STOCK REBUILD
     Remove only this invoice's original sale movement.
     Then reinsert the corrected invoice lines and let the existing
     production stock triggers apply the new Qty atomically.
     ---------------------------------------------------------- */
  if v_stock_rebuild then
    perform pg_advisory_xact_lock(hashtext('BB_STOCK_WRITE'));

    select s.stock_movement_id
    into v_stock_movement_id
    from public.sales_stock_sync s
    where s.invoice_id=v_invoice.invoice_id
    for update;

    if v_invoice.batch_id is not null then
      select *
      into v_batch
      from public.stock_batches b
      where b.batch_id=v_invoice.batch_id
      for update;

      if not found then
        raise exception 'Linked Batch % was not found',v_invoice.batch_id;
      end if;

      if upper(coalesce(v_batch.status,'')) in ('CANCELLED','CANCELED') then
        raise exception 'Cancelled Batch % cannot have sale Qty corrected',v_invoice.batch_id;
      end if;

      v_batch_original_status:=coalesce(v_batch.status,'Open');
      v_batch_original_closed_at:=v_batch.closed_at;
      v_batch_original_closed_by_staff_id:=v_batch.closed_by_staff_id;
      v_batch_original_closed_by_name:=v_batch.closed_by_name_snapshot;

      /*
       * Historical correction is not a new sale. A previously Closed/Cleared
       * batch may need to be reopened inside this transaction so the normal
       * production line trigger can re-apply the corrected sale safely.
       */
      update public.stock_batches
      set status='Open',
          cleared_at=null,
          closed_at=null,
          closed_by_staff_id=null,
          closed_by_name_snapshot=null,
          updated_at=now(),
          source_updated_at=now()
      where batch_id=v_invoice.batch_id;

      for v_activity in
        select
          a.product_code,
          a.qty,
          upper(coalesce(a.from_bucket,'')) as from_bucket
        from public.stock_activity a
        where a.movement_id=v_stock_movement_id
          and upper(coalesce(a.movement_type,''))='BATCH_SALE'
          and upper(coalesce(a.flow,''))='OUTFLOW'
        for update
      loop
        update public.stock_batch_items bi
        set
          pending_qty_snapshot =
            bi.pending_qty_snapshot + v_activity.qty,
          sold_qty_snapshot =
            greatest(bi.sold_qty_snapshot-v_activity.qty,0),
          zero_cost_pending_qty_snapshot =
            bi.zero_cost_pending_qty_snapshot
            + case when v_activity.from_bucket='BATCH_ZERO_COST'
                   then v_activity.qty else 0 end,
          zero_cost_sold_qty_snapshot =
            greatest(
              bi.zero_cost_sold_qty_snapshot
              - case when v_activity.from_bucket='BATCH_ZERO_COST'
                     then v_activity.qty else 0 end,
              0
            ),
          purchased_pending_qty_snapshot =
            bi.purchased_pending_qty_snapshot
            + case when v_activity.from_bucket='BATCH_PENDING'
                   then v_activity.qty else 0 end,
          purchased_sold_qty_snapshot =
            greatest(
              bi.purchased_sold_qty_snapshot
              - case when v_activity.from_bucket='BATCH_PENDING'
                     then v_activity.qty else 0 end,
              0
            ),
          source_updated_at=now(),
          updated_at=now()
        where bi.batch_id=v_invoice.batch_id
          and bi.product_code=v_activity.product_code;
      end loop;

      delete from public.stock_activity a
      where a.movement_id=v_stock_movement_id
        and upper(coalesce(a.movement_type,''))='BATCH_SALE'
        and upper(coalesce(a.flow,''))='OUTFLOW';

      update public.stock_batches b
      set
        sold_qty=(
          select coalesce(sum(bi.sold_qty_snapshot),0)
          from public.stock_batch_items bi
          where bi.batch_id=v_invoice.batch_id
        ),
        updated_at=now(),
        source_updated_at=now()
      where b.batch_id=v_invoice.batch_id;

      perform public.bb_stock_refresh_batch_status_internal(v_invoice.batch_id);

    else
      delete from public.stock_activity a
      where a.movement_id=v_stock_movement_id
        and upper(coalesce(a.movement_type,''))='DIRECT_SALE'
        and upper(coalesce(a.flow,''))='OUTFLOW';
    end if;

    delete from public.invoice_lines il
    where il.invoice_id=v_invoice.invoice_id;
  end if;

  /* ----------------------------------------------------------
     HEADER
     Invoice ID never changes. Invoice No. may be duplicated by design.
     Batch routing itself is intentionally not editable here.
     ---------------------------------------------------------- */
  update public.invoices i
  set
    invoice_no=v_new_invoice_no,
    invoice_date=v_invoice_date,
    customer_id=v_customer_id,
    customer_name_snapshot=v_customer_name,
    salesperson_staff_id=v_staff_id,
    salesperson_name_snapshot=v_staff_name,
    payment_method=v_payment_method,
    currency=v_currency,
    exchange_rate=v_exchange_rate,
    subtotal=v_subtotal,
    discount=v_discount,
    grand_total=v_grand,
    amount_paid=v_paid,
    outstanding=v_outstanding,
    credit_amount=v_outstanding,
    status=v_status,
    due_date=v_due_date,
    bank_payment=v_bank_payment,
    bank_reference=v_bank_reference,
    note=v_note,
    location_code=v_location_code,
    batch_number=v_invoice.batch_number,
    batch_id=v_invoice.batch_id
  where i.invoice_id=v_invoice.invoice_id;

  /* ----------------------------------------------------------
     LINES
     Rebuild only when Qty changed; otherwise update in place.
     ---------------------------------------------------------- */
  if v_stock_rebuild then
    for v_norm in
      select value
      from jsonb_array_elements(v_norm_items)
      order by (value->>'lineNo')::integer
    loop
      v_line_id:=v_norm->>'lineId';
      v_line_no:=(v_norm->>'lineNo')::integer;
      v_entry:=upper(coalesce(v_norm->>'entryType','EXACT'));
      v_product_code:=nullif(v_norm->>'productCode','');
      v_group_code:=nullif(v_norm->>'productGroupCode','');
      v_display_code:=coalesce(
        nullif(v_norm->>'displayProductCode',''),
        v_product_code,
        v_group_code
      );
      v_product_name:=nullif(v_norm->>'productName','');
      v_barcode:=nullif(v_norm->>'productBarcode','');
      v_product_note:=nullif(v_norm->>'productNote','');
      v_unit:=nullif(v_norm->>'unit','');
      v_qty:=(v_norm->>'qty')::numeric;
      v_price:=(v_norm->>'unitPrice')::numeric;
      v_old_alloc:=v_norm->'oldStockAllocation';
      v_new_alloc:=null;

      if v_invoice.batch_id is not null and v_entry='GROUP' then
        v_new_alloc:='[]'::jsonb;
        v_need:=v_qty;

        for v_r in
          select
            r.product_code,
            greatest(r.difference_qty,0) as available
          from public.v_batch_reconciliation r
          join public.product_group_mapping m
            on m.product_code=r.product_code
           and m.group_code=v_group_code
           and m.use_group=true
           and lower(m.status)='active'
          where r.batch_id=v_invoice.batch_id
          order by r.product_code
        loop
          exit when v_need<=0.000001;
          v_take:=least(v_need,v_r.available);

          if v_take>0 then
            v_new_alloc :=
              v_new_alloc ||
              jsonb_build_array(
                jsonb_build_object(
                  'productCode',v_r.product_code,
                  'qty',v_take
                )
              );
            v_need:=v_need-v_take;
          end if;
        end loop;

        if v_need>0.000001 then
          raise exception
            'Batch % does not have enough remaining stock for Group % (short by %)',
            v_invoice.batch_id,
            v_group_code,
            v_need;
        end if;

      elsif v_invoice.batch_id is null then
        if v_entry<>'EXACT' then
          raise exception 'Direct Sale correction requires an exact Product';
        end if;

        select
          coalesce(sum(
            case
              when upper(replace(replace(coalesce(x->>'source',''),'-','_'),' ','_'))='PURCHASED'
              then coalesce(nullif(x->>'qty','')::numeric,0)
              else 0
            end
          ),0),
          coalesce(sum(
            case
              when upper(replace(replace(coalesce(x->>'source',''),'-','_'),' ','_'))='ZERO_COST'
              then coalesce(nullif(x->>'qty','')::numeric,0)
              else 0
            end
          ),0)
        into v_old_purchased,v_old_zero
        from jsonb_array_elements(
          case
            when jsonb_typeof(v_old_alloc)='array'
            then v_old_alloc
            else '[]'::jsonb
          end
        ) x;

        v_old_alloc_total:=v_old_purchased+v_old_zero;

        if v_old_alloc_total<=0.000001 then
          v_new_alloc :=
            jsonb_build_array(
              jsonb_build_object('source','PURCHASED','qty',v_qty)
            );
        elsif v_old_purchased>0 and v_old_zero>0 then
          v_new_purchased :=
            round(v_qty*(v_old_purchased/v_old_alloc_total),6);
          v_new_zero:=v_qty-v_new_purchased;

          v_new_alloc:='[]'::jsonb;

          if v_new_purchased>0.000001 then
            v_new_alloc :=
              v_new_alloc ||
              jsonb_build_array(
                jsonb_build_object('source','PURCHASED','qty',v_new_purchased)
              );
          end if;

          if v_new_zero>0.000001 then
            v_new_alloc :=
              v_new_alloc ||
              jsonb_build_array(
                jsonb_build_object('source','ZERO_COST','qty',v_new_zero)
              );
          end if;
        elsif v_old_zero>0 then
          v_new_alloc :=
            jsonb_build_array(
              jsonb_build_object('source','ZERO_COST','qty',v_qty)
            );
        else
          v_new_alloc :=
            jsonb_build_array(
              jsonb_build_object('source','PURCHASED','qty',v_qty)
            );
        end if;
      end if;

      insert into public.invoice_lines(
        line_id,
        invoice_id,
        invoice_no_snapshot,
        line_no,
        entry_type,
        product_code,
        product_group_code,
        display_product_code,
        product_name_snapshot,
        product_barcode_snapshot,
        product_note,
        qty,
        unit_snapshot,
        unit_price,
        line_total,
        stock_allocation_json
      )
      values(
        v_line_id,
        v_invoice.invoice_id,
        v_new_invoice_no,
        v_line_no,
        v_entry,
        v_product_code,
        v_group_code,
        v_display_code,
        v_product_name,
        v_barcode,
        v_product_note,
        v_qty,
        v_unit,
        v_price,
        v_qty*v_price,
        v_new_alloc
      );
    end loop;
  else
    for v_norm in
      select value
      from jsonb_array_elements(v_norm_items)
    loop
      update public.invoice_lines il
      set
        invoice_no_snapshot=v_new_invoice_no,
        product_name_snapshot=nullif(v_norm->>'productName',''),
        product_barcode_snapshot=nullif(v_norm->>'productBarcode',''),
        product_note=nullif(v_norm->>'productNote',''),
        unit_snapshot=nullif(v_norm->>'unit',''),
        unit_price=(v_norm->>'unitPrice')::numeric,
        line_total=(v_norm->>'qty')::numeric*(v_norm->>'unitPrice')::numeric
      where il.invoice_id=v_invoice.invoice_id
        and il.line_id=v_norm->>'lineId';
    end loop;
  end if;

  /*
   * Finalize Batch status after the corrected lines have been re-applied.
   * If the old batch was Closed and the corrected sale still leaves zero
   * pending stock, preserve the historical Closed status. If correction
   * creates remaining stock, it must be Open again so responsibility is live.
   */
  if v_stock_rebuild and v_invoice.batch_id is not null then
    select coalesce(sum(greatest(bi.pending_qty_snapshot,0)),0)
    into v_batch_pending_after
    from public.stock_batch_items bi
    where bi.batch_id=v_invoice.batch_id;

    if upper(coalesce(v_batch_original_status,''))='CLOSED'
       and v_batch_pending_after<=0.000001
    then
      update public.stock_batches
      set status='Closed',
          cleared_at=coalesce(cleared_at,v_batch.cleared_at),
          closed_at=coalesce(v_batch_original_closed_at,now()),
          closed_by_staff_id=v_batch_original_closed_by_staff_id,
          closed_by_name_snapshot=v_batch_original_closed_by_name,
          updated_at=now(),
          source_updated_at=now()
      where batch_id=v_invoice.batch_id;
    else
      perform public.bb_stock_refresh_batch_status_internal(v_invoice.batch_id);
    end if;
  end if;

  /* Re-price existing reversal rows when the invoice price was corrected. */
  update public.sales_returns sr
  set
    invoice_no_snapshot=v_new_invoice_no,
    customer_id=v_customer_id,
    customer_name_snapshot=v_customer_name,
    unit_price=il.unit_price,
    return_amount=sr.qty*il.unit_price
  from public.invoice_lines il
  where sr.invoice_id=v_invoice.invoice_id
    and il.invoice_id=v_invoice.invoice_id
    and sr.line_id=il.line_id;

  /* ----------------------------------------------------------
     INITIAL INVOICE PAYMENT
     Preserve later AR collection records.
     ---------------------------------------------------------- */
  select coalesce(sum(pa.applied_amount),0)
  into v_other_paid
  from public.payment_allocations pa
  where pa.invoice_id=v_invoice.invoice_id;

  select
    v_other_paid
    +
    coalesce(sum(p.amount),0)
  into v_other_paid
  from public.payments p
  where p.invoice_id=v_invoice.invoice_id
    and lower(coalesce(p.payment_source,''))<>'invoice'
    and not exists(
      select 1
      from public.payment_allocations pa
      where pa.payment_id=p.payment_id
    );

  v_initial_needed:=greatest(v_paid-v_other_paid,0);

  select min(p.payment_id)
  into v_payment_id
  from public.payments p
  where p.invoice_id=v_invoice.invoice_id
    and lower(coalesce(p.payment_source,''))='invoice';

  v_payment_method_normalized :=
    case
      when v_payment_method in ('Bank','Partially Paid in Bank')
      then 'Bank'
      else 'Cash'
    end;

  if v_has_non_invoice_payments then
    update public.payments p
    set
      invoice_no_snapshot=v_new_invoice_no,
      customer_id=v_customer_id,
      customer_name_snapshot=v_customer_name
    where p.invoice_id=v_invoice.invoice_id;
  else
    if v_initial_needed>0.000001 then
      if v_payment_id is null then
        v_payment_id :=
          public.bb_next_prefixed_id(
            'public.payments'::regclass,
            'payment_id',
            'PAY',
            4
          );

        insert into public.payments(
          payment_id,
          invoice_id,
          invoice_no_snapshot,
          payment_date,
          customer_id,
          customer_name_snapshot,
          location_code,
          salesperson_staff_id,
          salesperson_name_snapshot,
          payment_method,
          bank_payment,
          bank_reference,
          currency,
          exchange_rate,
          amount,
          note,
          transaction_id,
          payment_source
        )
        values(
          v_payment_id,
          v_invoice.invoice_id,
          v_new_invoice_no,
          v_invoice_date,
          v_customer_id,
          v_customer_name,
          v_location_code,
          v_staff_id,
          v_staff_name,
          v_payment_method_normalized,
          case when v_payment_method_normalized='Bank' then v_bank_payment else null end,
          case when v_payment_method_normalized='Bank' then v_bank_reference else null end,
          v_currency,
          v_exchange_rate,
          v_initial_needed,
          'Corrected from Invoice History',
          case when v_payment_method_normalized='Bank' then v_bank_reference else null end,
          'Invoice'
        );
      else
        update public.payments p
        set
          invoice_no_snapshot=v_new_invoice_no,
          payment_date=v_invoice_date,
          customer_id=v_customer_id,
          customer_name_snapshot=v_customer_name,
          location_code=v_location_code,
          salesperson_staff_id=v_staff_id,
          salesperson_name_snapshot=v_staff_name,
          payment_method=v_payment_method_normalized,
          bank_payment=case when v_payment_method_normalized='Bank' then v_bank_payment else null end,
          bank_reference=case when v_payment_method_normalized='Bank' then v_bank_reference else null end,
          currency=v_currency,
          exchange_rate=v_exchange_rate,
          amount=v_initial_needed,
          transaction_id=case when v_payment_method_normalized='Bank' then v_bank_reference else null end,
          updated_at=now()
        where p.payment_id=v_payment_id;
      end if;
    else
      delete from public.payments p
      where p.invoice_id=v_invoice.invoice_id
        and lower(coalesce(p.payment_source,''))='invoice'
        and not exists(
          select 1
          from public.payment_allocations pa
          where pa.payment_id=p.payment_id
        );
    end if;
  end if;

  /* ----------------------------------------------------------
     IDENTITY SNAPSHOTS ACROSS THE WHOLE FLOW
     Keep invoice_id stable; synchronize human-facing Invoice No.
     and Customer snapshots everywhere linked by invoice_id.
     ---------------------------------------------------------- */
  update public.invoice_lines
  set invoice_no_snapshot=v_new_invoice_no
  where invoice_id=v_invoice.invoice_id;

  update public.payments
  set
    invoice_no_snapshot=v_new_invoice_no,
    customer_id=v_customer_id,
    customer_name_snapshot=v_customer_name
  where invoice_id=v_invoice.invoice_id;

  update public.payment_allocations
  set invoice_no_snapshot=v_new_invoice_no
  where invoice_id=v_invoice.invoice_id;

  update public.sales_returns
  set
    invoice_no_snapshot=v_new_invoice_no,
    customer_id=v_customer_id,
    customer_name_snapshot=v_customer_name
  where invoice_id=v_invoice.invoice_id;

  update public.sales_stock_sync
  set
    invoice_no_snapshot=v_new_invoice_no,
    invoice_date=v_invoice_date,
    updated_at=now()
  where invoice_id=v_invoice.invoice_id;

  update public.ar_request_allocations
  set invoice_no_snapshot=v_new_invoice_no
  where invoice_id=v_invoice.invoice_id;

  update public.daily_cash_close_invoices
  set
    invoice_no_snapshot=v_new_invoice_no,
    invoice_date=v_invoice_date,
    customer_id=v_customer_id,
    customer_name_snapshot=v_customer_name
  where invoice_id=v_invoice.invoice_id;

  update public.daily_cash_request_invoices
  set
    invoice_no_snapshot=v_new_invoice_no,
    invoice_date=v_invoice_date,
    customer_id=v_customer_id,
    customer_name_snapshot=v_customer_name
  where invoice_id=v_invoice.invoice_id;

  update public.daily_receivable_cash_collections
  set
    invoice_no_snapshot=v_new_invoice_no,
    invoice_date=v_invoice_date,
    customer_id=v_customer_id,
    customer_name_snapshot=v_customer_name
  where invoice_id=v_invoice.invoice_id;

  update public.telegram_invoice_jobs
  set
    invoice_no_snapshot=v_new_invoice_no,
    customer_id=v_customer_id,
    customer_name_snapshot=v_customer_name,
    currency=v_currency,
    grand_total=v_grand,
    amount_paid=v_paid,
    outstanding=v_outstanding,
    updated_at=now()
  where invoice_id=v_invoice.invoice_id;

  /* Original sale stock rows. */
  select s.stock_movement_id
  into v_stock_movement_id
  from public.sales_stock_sync s
  where s.invoice_id=v_invoice.invoice_id;

  if v_stock_movement_id is not null then
    update public.stock_activity a
    set
      activity_date=v_invoice_date,
      reference_no=v_new_invoice_no,
      related_invoice_no=v_new_invoice_no,
      customer_id=v_customer_id,
      customer_name_snapshot=v_customer_name,
      source_id=v_customer_id,
      source_name=v_customer_name
    where a.movement_id=v_stock_movement_id
      and upper(coalesce(a.movement_type,'')) in ('DIRECT_SALE','BATCH_SALE');
  end if;

  /* Reversal stock rows use return IDs, so update them without relying on
     Invoice No. uniqueness. */
  update public.stock_activity a
  set
    related_invoice_no=v_new_invoice_no,
    customer_id=v_customer_id,
    customer_name_snapshot=v_customer_name,
    source_id=v_customer_id,
    source_name=v_customer_name
  where exists(
    select 1
    from public.sales_returns sr
    where sr.invoice_id=v_invoice.invoice_id
      and (
        a.client_request_id like ('BATCH-RETURN:'||sr.return_id||':%')
        or
        a.client_request_id like ('DIRECT-RETURN:'||sr.return_id||':%')
      )
  );

  if v_identity_or_financial_change then
    update public.ar_payment_requests r
    set
      status='Rejected',
      reviewed_by_name_snapshot='System',
      reviewed_by_user_id=null,
      reviewed_at=now(),
      reject_reason='Invoice was corrected in Invoice History. Submit a new request using the corrected invoice details.',
      updated_at=now()
    where lower(coalesce(r.status,''))='processing'
      and exists(
        select 1
        from public.ar_request_allocations a
        where a.request_id=r.request_id
          and a.invoice_id=v_invoice.invoice_id
      );
  end if;

  perform public.bb_stock_touch_revision_internal();

  select *
  into v_final_invoice
  from public.invoices i
  where i.invoice_id=v_invoice.invoice_id;

  v_audit_id :=
    public.bb_next_prefixed_id(
      'public.sales_database_edit_history'::regclass,
      'audit_id',
      'AUD',
      6
    );

  insert into public.sales_database_edit_history(
    audit_id,
    occurred_at,
    module,
    record_id,
    record_no,
    action,
    field_name,
    old_value,
    new_value,
    reason,
    admin_legacy_id,
    admin_name_snapshot
  )
  values(
    v_audit_id,
    now(),
    'Invoice History',
    v_invoice.invoice_id,
    v_new_invoice_no,
    'UPDATE',
    'Invoice Correction',
    v_old_snapshot::text,
    p_payload::text,
    'Linked Supabase Invoice History correction',
    null,
    v_admin_name
  );

  return jsonb_build_object(
    'success',true,
    'version','INVOICE-HISTORY-EDIT-V2',
    'invoiceId',v_invoice.invoice_id,
    'oldInvoiceNo',v_invoice.invoice_no,
    'invoiceNo',v_final_invoice.invoice_no,
    'customerId',v_final_invoice.customer_id,
    'customer',v_final_invoice.customer_name_snapshot,
    'subtotal',v_final_invoice.subtotal,
    'grandTotal',v_final_invoice.grand_total,
    'amountPaid',v_final_invoice.amount_paid,
    'outstanding',v_final_invoice.outstanding,
    'stockRebuilt',v_stock_rebuild,
    'revision',public.bb_sales_history_revision()
  );
end;
$function$
