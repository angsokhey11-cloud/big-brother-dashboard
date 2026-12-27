CREATE OR REPLACE FUNCTION public.bb_stock_batch_report(p_batch_id text DEFAULT NULL::text, p_include_closed boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_batches jsonb;v_batch jsonb;v_revision text;v_can_close boolean;
begin
  if not public.bb_is_active_user() or not (public.bb_has_module_access('Stock Report','view') or public.bb_has_module_access('Stock Management','view')) then raise exception 'Stock Batch Report access denied'; end if;
  if not public.bb_stock_ready_internal() then raise exception 'Stock Supabase cutover is not ready yet'; end if;
  v_revision:=(select revision::text from public.stock_cutover_state where state_id='MAIN');
  v_can_close:=public.bb_has_module_access('Stock Management','edit');

  if nullif(trim(coalesce(p_batch_id,'')),'') is not null then
    select jsonb_build_object(
      'batchId',b.batch_id,'batchDate',b.batch_date::text,'salesmanStaffId',coalesce(b.salesman_staff_id,''),'salesmanName',coalesce(b.salesman_name_snapshot,''),
      'driverStaffId',coalesce(b.driver_staff_id,''),'driverName',coalesce(b.driver_name_snapshot,''),'driver2StaffId',coalesce(b.driver2_staff_id,''),'driver2Name',coalesce(b.driver2_name_snapshot,''),
      'locationCode',b.location_code,'locationName',coalesce(b.location_name_snapshot,l.location_name,b.location_code),'status',b.status,
      'issuedQty',coalesce(t.issued,0),'soldQty',coalesce(t.sold,0),'backSaleQty',coalesce(t.back_sale,0),'damagedQty',coalesce(t.damaged,0),
      'otherOutQty',coalesce(t.other_out,0),'remainingQty',coalesce(t.pending,0),'totalRemainingQty',coalesce(t.pending,0),
      'note',coalesce(b.note,''),'clearedAt',coalesce(b.cleared_at::text,''),'closedAt',coalesce(b.closed_at::text,''),
      'closedByStaffId',coalesce(b.closed_by_staff_id,''),'closedByName',coalesce(b.closed_by_name_snapshot,''),
      'balanced',coalesce(t.integrity_ok,false),
      'closeEligible',upper(coalesce(b.status,''))='CLEARED' and coalesce(t.pending,0)<=0.000001 and coalesce(t.integrity_ok,false),
      'canClose',v_can_close,
      'invoiceCount',(select count(*) from public.invoices i where i.batch_id=b.batch_id),
      'lines',coalesce((select jsonb_agg(jsonb_build_object(
        'productCode',i.product_code,'productName',coalesce(i.product_name_snapshot,p.product_name,i.product_code),'unit',coalesce(i.unit_snapshot,p.unit,''),
        'issuedQty',i.issued_qty,'invoiceSoldQty',i.sold_qty_snapshot,'soldQty',i.sold_qty_snapshot,'backSaleQty',i.back_sale_qty,
        'damagedQty',i.damaged_qty,'otherOutQty',i.other_out_qty,'differenceQty',i.pending_qty_snapshot,'remainingQty',i.pending_qty_snapshot,
        'itemStatus',case when i.pending_qty_snapshot<=0.000001 then 'Cleared' else 'Available' end,
        'integrityStatus',case when abs(i.pending_qty_snapshot-(i.issued_qty-i.sold_qty_snapshot-i.back_sale_qty-i.damaged_qty-i.other_out_qty))<0.000001 then 'Balanced' else 'Mismatch' end
      ) order by coalesce(i.product_name_snapshot,p.product_name,i.product_code)) from public.stock_batch_items i left join public.products p on p.product_code=i.product_code where i.batch_id=b.batch_id),'[]'::jsonb),
      'totals',jsonb_build_object('issuedQty',coalesce(t.issued,0),'invoiceSoldQty',coalesce(t.sold,0),'soldQty',coalesce(t.sold,0),'backSaleQty',coalesce(t.back_sale,0),'damagedQty',coalesce(t.damaged,0),'otherOutQty',coalesce(t.other_out,0),'differenceQty',coalesce(t.pending,0),'remainingQty',coalesce(t.pending,0)),
      'invoices',coalesce((select jsonb_agg(jsonb_build_object('invoiceId',q.invoice_id,'invoiceNo',q.invoice_no,'invoiceDate',q.invoice_date::text,'customer',q.customer_name_snapshot,'currency',q.currency,'grandTotal',q.grand_total,'qty',q.qty,'products',q.products) order by q.invoice_date desc,q.invoice_no desc)
        from (select i.invoice_id,i.invoice_no,i.invoice_date,i.customer_name_snapshot,i.currency,i.grand_total,coalesce(sum(s.qty),0) qty,coalesce(jsonb_agg(jsonb_build_object('productCode',s.product_code,'qty',s.qty)) filter(where s.product_code is not null),'[]'::jsonb) products from public.invoices i left join public.v_invoice_stock_sales s on s.invoice_id=i.invoice_id where i.batch_id=b.batch_id group by i.invoice_id) q),'[]'::jsonb)
    ) into v_batch
    from public.stock_batches b left join public.locations l on l.location_code=b.location_code
    left join lateral (
      select coalesce(sum(i.issued_qty),0) issued,coalesce(sum(i.sold_qty_snapshot),0) sold,coalesce(sum(i.back_sale_qty),0) back_sale,
        coalesce(sum(i.damaged_qty),0) damaged,coalesce(sum(i.other_out_qty),0) other_out,coalesce(sum(i.pending_qty_snapshot),0) pending,
        coalesce(bool_and(abs(i.pending_qty_snapshot-(i.issued_qty-i.sold_qty_snapshot-i.back_sale_qty-i.damaged_qty-i.other_out_qty))<0.000001) and count(*)>0,false) integrity_ok
      from public.stock_batch_items i where i.batch_id=b.batch_id
    ) t on true
    where b.batch_id=trim(p_batch_id) and public.bb_has_location_access(b.location_code);
    if v_batch is null then raise exception 'Batch % was not found or access denied',trim(p_batch_id); end if;
    return jsonb_build_object('success',true,'version','BATCH-V2','revision',v_revision,'generatedAt',to_char(now() at time zone 'Asia/Phnom_Penh','YYYY-MM-DD HH24:MI:SS'),'batch',v_batch);
  end if;

  select coalesce(jsonb_agg(q.row_json order by q.batch_date desc,q.batch_id desc),'[]'::jsonb) into v_batches
  from (
    select b.batch_id,b.batch_date,jsonb_build_object(
      'batchId',b.batch_id,'batchDate',b.batch_date::text,'salesmanStaffId',coalesce(b.salesman_staff_id,''),'salesmanName',coalesce(b.salesman_name_snapshot,''),
      'driverName',coalesce(b.driver_name_snapshot,''),'driver2Name',coalesce(b.driver2_name_snapshot,''),'locationCode',b.location_code,
      'locationName',coalesce(b.location_name_snapshot,l.location_name,b.location_code),'status',b.status,
      'issuedQty',coalesce(t.issued,0),'soldQty',coalesce(t.sold,0),'backSaleQty',coalesce(t.back_sale,0),'damagedQty',coalesce(t.damaged,0),'otherOutQty',coalesce(t.other_out,0),
      'remainingQty',coalesce(t.pending,0),'totalRemainingQty',coalesce(t.pending,0),'balanced',coalesce(t.integrity_ok,false),
      'closeEligible',upper(coalesce(b.status,''))='CLEARED' and coalesce(t.pending,0)<=0.000001 and coalesce(t.integrity_ok,false),
      'canClose',v_can_close,'invoiceCount',(select count(*) from public.invoices i where i.batch_id=b.batch_id),
      'lineCount',(select count(*) from public.stock_batch_items i where i.batch_id=b.batch_id),
      'totals',jsonb_build_object('issuedQty',coalesce(t.issued,0),'invoiceSoldQty',coalesce(t.sold,0),'soldQty',coalesce(t.sold,0),'backSaleQty',coalesce(t.back_sale,0),'damagedQty',coalesce(t.damaged,0),'otherOutQty',coalesce(t.other_out,0),'differenceQty',coalesce(t.pending,0),'remainingQty',coalesce(t.pending,0)),
      'clearedAt',coalesce(b.cleared_at::text,''),'closedAt',coalesce(b.closed_at::text,''),'closedByName',coalesce(b.closed_by_name_snapshot,'')
    ) row_json
    from public.stock_batches b left join public.locations l on l.location_code=b.location_code
    left join lateral (
      select coalesce(sum(i.issued_qty),0) issued,coalesce(sum(i.sold_qty_snapshot),0) sold,coalesce(sum(i.back_sale_qty),0) back_sale,
        coalesce(sum(i.damaged_qty),0) damaged,coalesce(sum(i.other_out_qty),0) other_out,coalesce(sum(i.pending_qty_snapshot),0) pending,
        coalesce(bool_and(abs(i.pending_qty_snapshot-(i.issued_qty-i.sold_qty_snapshot-i.back_sale_qty-i.damaged_qty-i.other_out_qty))<0.000001) and count(*)>0,false) integrity_ok
      from public.stock_batch_items i where i.batch_id=b.batch_id
    ) t on true
    where (p_include_closed or upper(coalesce(b.status,''))<>'CLOSED')
      and upper(coalesce(b.status,'')) not in ('CANCELLED','CANCELED') and public.bb_has_location_access(b.location_code)
  ) q;
  return jsonb_build_object('success',true,'version','BATCH-V2','revision',v_revision,'generatedAt',to_char(now() at time zone 'Asia/Phnom_Penh','YYYY-MM-DD HH24:MI:SS'),'batches',v_batches,'canClose',v_can_close);
end;
$function$
