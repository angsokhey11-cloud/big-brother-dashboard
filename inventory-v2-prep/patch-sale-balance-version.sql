-- Existing authorization remains intact; V2 exposes canonical availability
-- and an explicit version marker. Technical balances stay for old UI reads.
begin;
do $patch$
declare d text:=pg_get_functiondef('public.bb_sales_direct_stock_balances()'::regprocedure);p text;
begin
 if md5(d)<>'3c609c3a6582fe9332f018d8dd73d8b2' then raise exception 'Sale balance source changed';end if;
 d:=replace(d,E'\r\n',E'\n');p:=d;
 d:=replace(d,$old$          'totalAvailable',

            round($old$,$new$          'totalAvailable',
            case when (select enabled from bb_inventory_v2.control where singleton) then
              coalesce((select sum(l.qty) from bb_inventory_v2.lot l where l.product_code=p.product_code and l.pool_key='GOOD'
                and l.scope_key='W:'||public.bb_stock_default_warehouse_internal()),0)
            else round($new$);
 if d=p then raise exception 'Canonical sale balance anchor missing';end if;
 p:=d;
 d:=replace(d,$old$              6
            )

        )$old$,$new$              6
            ) end

        )$new$);
 if d=p then raise exception 'Canonical sale balance end anchor missing';end if;
 p:=d;
 d:=replace(d,$old$      'balances',
        v_balances$old$,$new$      'inventoryCostVersion',case when (select enabled from bb_inventory_v2.control where singleton) then 2 else 1 end,
      'balances',
        v_balances$new$);
 if d=p then raise exception 'Sale costing version anchor missing';end if;
 execute d;
end $patch$;
commit;
