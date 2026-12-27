CREATE OR REPLACE FUNCTION public.bb_invoice_reversal_direct_source_balance_v2_internal(p_line_id text)
 RETURNS TABLE(sold_qty numeric, original_purchased_qty numeric, original_zero_cost_qty numeric, returned_purchased_qty numeric, returned_zero_cost_qty numeric, remaining_purchased_qty numeric, remaining_zero_cost_qty numeric, ambiguous_previous_return_qty numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$


declare


  v_line
    public.invoice_lines%rowtype;


  v_invoice
    public.invoices%rowtype;


  v_return
    public.sales_returns%rowtype;


  v_elem jsonb;


  v_source text;

  v_qty numeric;


  v_has_original_source boolean :=
    false;


  v_has_return_source boolean;


begin


  /* ==========================================================
     LOAD INVOICE LINE
     ========================================================== */

  select *

  into
    v_line

  from public.invoice_lines

  where line_id =
        p_line_id;


  if not found then

    raise exception
      'Invoice line was not found';

  end if;



  select *

  into
    v_invoice

  from public.invoices

  where invoice_id =
        v_line.invoice_id;


  if not found then

    raise exception
      'Invoice was not found';

  end if;



  sold_qty :=

    coalesce(
      v_line.qty,
      0
    );


  original_purchased_qty :=
    0;


  original_zero_cost_qty :=
    0;


  returned_purchased_qty :=
    0;


  returned_zero_cost_qty :=
    0;


  remaining_purchased_qty :=
    0;


  remaining_zero_cost_qty :=
    0;


  ambiguous_previous_return_qty :=
    0;



  /* ==========================================================
     BATCH INVOICE

     Batch source allocation is handled by the existing
     Batch Return engine.

     Return neutral Direct-Sale source values so the V2 Detail
     RPC can safely render Batch invoices.
     ========================================================== */

  if v_invoice.batch_id is not null then

    return next;

    return;

  end if;



  /* ==========================================================
     DIRECT SALE ORIGINAL SOURCE

     New Direct Sale:

     [
       {"source":"PURCHASED","qty":6},
       {"source":"ZERO_COST","qty":4}
     ]

     Legacy Direct Sale:
     no explicit source
     → Purchased
     ========================================================== */

  if

    jsonb_typeof(
      v_line.stock_allocation_json
    )
    =
    'array'

  then


    for v_elem in

      select value

      from jsonb_array_elements(
        v_line.stock_allocation_json
      )

    loop


      if not (
        v_elem ? 'source'
      )
      then

        continue;

      end if;



      v_has_original_source :=
        true;



      v_source :=

        upper(

          replace(

            replace(

              trim(
                coalesce(
                  v_elem->>'source',
                  ''
                )
              ),

              '-',
              '_'

            ),

            ' ',
            '_'

          )

        );



      v_qty :=

        coalesce(

          nullif(
            v_elem->>'qty',
            ''
          )::numeric,

          0

        );



      if v_source = 'PURCHASED' then


        original_purchased_qty :=

          original_purchased_qty
          +
          v_qty;



      elsif v_source = 'ZERO_COST' then


        original_zero_cost_qty :=

          original_zero_cost_qty
          +
          v_qty;


      end if;


    end loop;


  end if;



  /* ==========================================================
     LEGACY DIRECT SALE

     Before Source-Aware Direct Sale existed:
     Direct Sale = Purchased Warehouse only.
     ========================================================== */

  if not v_has_original_source then


    original_purchased_qty :=
      sold_qty;


    original_zero_cost_qty :=
      0;


  end if;



  /* ==========================================================
     PREVIOUS RETURNS
     ========================================================== */

  for v_return in

    select *

    from public.sales_returns

    where line_id =
          v_line.line_id

    order by

      created_at,
      return_id

  loop


    v_has_return_source :=
      false;



    if

      jsonb_typeof(
        v_return.stock_allocation_json
      )
      =
      'array'

    then


      for v_elem in

        select value

        from jsonb_array_elements(
          v_return.stock_allocation_json
        )

      loop


        if not (
          v_elem ? 'source'
        )
        then

          continue;

        end if;



        v_has_return_source :=
          true;



        v_source :=

          upper(

            replace(

              replace(

                trim(
                  coalesce(
                    v_elem->>'source',
                    ''
                  )
                ),

                '-',
                '_'

              ),

              ' ',
              '_'

            )

          );



        v_qty :=

          coalesce(

            nullif(
              v_elem->>'qty',
              ''
            )::numeric,

            0

          );



        if v_source = 'PURCHASED' then


          returned_purchased_qty :=

            returned_purchased_qty
            +
            v_qty;



        elsif v_source = 'ZERO_COST' then


          returned_zero_cost_qty :=

            returned_zero_cost_qty
            +
            v_qty;


        end if;


      end loop;


    end if;



    /* ========================================================
       OLD RETURN WITHOUT SOURCE

       Single-source Direct Sale:
       safe to infer.

       Historical Mixed Direct Sale without return-source data:
       ambiguous → manual review.
       ======================================================== */

    if not v_has_return_source then


      if

        original_purchased_qty
        >
        0.000001

        and

        original_zero_cost_qty
        <=
        0.000001

      then


        returned_purchased_qty :=

          returned_purchased_qty
          +
          v_return.qty;



      elsif

        original_zero_cost_qty
        >
        0.000001

        and

        original_purchased_qty
        <=
        0.000001

      then


        returned_zero_cost_qty :=

          returned_zero_cost_qty
          +
          v_return.qty;



      else


        ambiguous_previous_return_qty :=

          ambiguous_previous_return_qty
          +
          v_return.qty;


      end if;


    end if;


  end loop;



  /* ==========================================================
     REMAINING SOURCE BALANCE
     ========================================================== */

  remaining_purchased_qty :=

    greatest(

      original_purchased_qty
      -
      returned_purchased_qty,

      0

    );



  remaining_zero_cost_qty :=

    greatest(

      original_zero_cost_qty
      -
      returned_zero_cost_qty,

      0

    );



  return next;


end;

$function$
