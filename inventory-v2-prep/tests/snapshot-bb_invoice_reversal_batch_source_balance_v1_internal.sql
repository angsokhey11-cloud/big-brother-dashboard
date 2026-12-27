CREATE OR REPLACE FUNCTION public.bb_invoice_reversal_batch_source_balance_v1_internal(p_line_id text)
 RETURNS TABLE(original_purchased_qty numeric, original_zero_cost_qty numeric, returned_purchased_qty numeric, returned_zero_cost_qty numeric, remaining_purchased_qty numeric, remaining_zero_cost_qty numeric, ambiguous_previous_return_qty numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
WITH original AS (
 SELECT
   coalesce(sum((x->>'qty')::numeric) FILTER (WHERE upper(x->>'source')='PURCHASED'),0) AS p,
   coalesce(sum((x->>'qty')::numeric) FILTER (WHERE upper(x->>'source')='ZERO_COST'),0) AS z
 FROM public.invoice_lines il
 CROSS JOIN LATERAL jsonb_array_elements(coalesce(il.stock_allocation_json,'[]'::jsonb)) x
 WHERE il.line_id=p_line_id
), previous AS (
 SELECT
  coalesce(sum((x->>'qty')::numeric) FILTER(WHERE upper(x->>'source')='PURCHASED'),0) AS p,
  coalesce(sum((x->>'qty')::numeric) FILTER(WHERE upper(x->>'source')='ZERO_COST'),0) AS z
 FROM public.sales_returns sr
 CROSS JOIN LATERAL jsonb_array_elements(coalesce(sr.stock_allocation_json,'[]'::jsonb)) x
 WHERE sr.line_id=p_line_id
), missing AS (
 SELECT coalesce(sum(sr.qty),0) AS qty
 FROM public.sales_returns sr WHERE sr.line_id=p_line_id
 AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(sr.stock_allocation_json,'[]'::jsonb)) x WHERE x ? 'source')
)
SELECT o.p,o.z,pr.p,pr.z,greatest(o.p-pr.p,0),greatest(o.z-pr.z,0),m.qty
FROM original o,previous pr,missing m
$function$
