-- Candidate. Keep names, signatures, security, grants and legacy body for
-- pre-cutover periods. Abort if actual catalog source has changed.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_cogs_daily_report(date)'::regprocedure); prev text;
begin
 if md5(d)<>'5e8d71cfa0d8f775b7473ba139ebf4de' then raise exception 'Daily COGS source changed';end if;
 prev:=d;
 d:=replace(d,'  with rows as (',$new$  if bb_inventory_v2.is_v2_period(p_date,p_date+1) then
    return bb_inventory_v2.cogs_report_json(p_date,p_date+1,'day');
  end if;
  with rows as ($new$);
 if d=prev then raise exception 'Daily COGS anchor missing';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_cogs_monthly_report(integer,integer)'::regprocedure); prev text;
begin
 if md5(d)<>'d02b77c98cdb645f9f636bbbafc3a320' then raise exception 'Monthly COGS source changed';end if;
 d:=replace(d,E'\r\n',E'\n');
 prev:=d;
 d:=replace(d,'  v_period_label :=',$new$  if bb_inventory_v2.is_v2_period(v_start_date,v_end_date) then
    return bb_inventory_v2.cogs_report_json(v_start_date,v_end_date,'month');
  end if;
  v_period_label :=$new$);
 if d=prev then raise exception 'Monthly COGS anchor missing';end if;
 execute d;
end $patch$;
do $patch$
declare d text:=pg_get_functiondef('public.bb_report_income_statement(integer,integer)'::regprocedure); prev text;
begin
 if md5(d)<>'5a20d79b7320189badc8e897cf0439f4' then raise exception 'Income Statement source changed';end if;
 prev:=d;
 d:=replace(d,'  v_start date;',$new$  v_stock jsonb; v_stock_net numeric:=0; v_report jsonb; v_purchase_variance jsonb; v_purchase_variance_net numeric:=0;
  v_start date;$new$);
 if d=prev then raise exception 'Income Statement declaration anchor missing';end if;
 prev:=d;
 d:=replace(d,'  v_after_nonop:=v_after_opex-v_nonop;',$new$  if bb_inventory_v2.is_v2_period(v_start,v_end) then
    v_stock:=bb_inventory_v2.stock_settlement_report(v_start,v_end);
    v_stock_net:=(v_stock->>'netUSD')::numeric;
    v_purchase_variance:=bb_inventory_v2.purchase_variance_report(v_start,v_end);
    v_purchase_variance_net:=(v_purchase_variance->>'varianceUSD')::numeric;
  end if;
  v_after_nonop:=v_after_opex+v_stock_net-v_purchase_variance_net-v_nonop;$new$);
 if d=prev then raise exception 'Income Statement operating result anchor missing';end if;
 prev:=d;
 d:=replace(d,'  return jsonb_build_object(','  v_report:=jsonb_build_object(');
 if d=prev then raise exception 'Income Statement response anchor missing';end if;
 prev:=d;
 d:=replace(d,E'  );\nend;\n$function$',$new$  );
  if v_stock is not null then
    v_report:=v_report||jsonb_build_object('version','MONTHLY-INCOME-STATEMENT-V4-UNIFIED-STOCK',
      'inventoryCostVersion',2,'stockSettlementSection',v_stock,'purchaseCostVarianceSection',v_purchase_variance);
    v_report:=jsonb_set(v_report,'{statement}',(v_report->'statement')||jsonb_build_object(
     'stockSettlementGainUSD',v_stock->'gainUSD','stockSettlementLossUSD',v_stock->'lossUSD',
     'stockSettlementNetUSD',v_stock_net,'purchaseCostVarianceUSD',v_purchase_variance_net,'operatingProfitUSD',round(v_after_opex+v_stock_net-v_purchase_variance_net,2)
    ));
  end if;
  return v_report;
end;
$function$$new$);
 if d=prev then raise exception 'Income Statement result anchor missing';end if;
 execute d;
end $patch$;
commit;
