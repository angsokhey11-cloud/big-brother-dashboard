CREATE OR REPLACE FUNCTION public.bb_stock_damage_record_recovery_payment(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

declare


  /* =======================================================
     INPUT
     ======================================================= */

  v_recovery_item_id bigint :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'recoveryItemId',
          ''
        )
      ),
      ''
    )::bigint;


  v_payment_date date :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'paymentDate',
          ''
        )
      ),
      ''
    )::date;


  v_currency text :=
    upper(
      trim(
        coalesce(
          p_payload ->> 'currency',
          'USD'
        )
      )
    );


  v_exchange_rate numeric :=
    coalesce(
      nullif(
        trim(
          coalesce(
            p_payload ->> 'exchangeRate',
            ''
          )
        ),
        ''
      )::numeric,
      1
    );


  v_payment_amount numeric :=
    coalesce(
      nullif(
        trim(
          coalesce(
            p_payload ->> 'paymentAmount',
            ''
          )
        ),
        ''
      )::numeric,
      0
    );


  v_payment_method text :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'paymentMethod',
          ''
        )
      ),
      ''
    );


  v_reference_no text :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'referenceNo',
          ''
        )
      ),
      ''
    );


  v_note text :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'note',
          ''
        )
      ),
      ''
    );



  /* =======================================================
     RECOVERY
     ======================================================= */

  v_recovery_value numeric;

  v_recovered_before numeric;

  v_outstanding_before numeric;

  v_payment_amount_usd numeric;

  v_recovered_after numeric;

  v_outstanding_after numeric;

  v_status_after text;


  v_client_id text;

  v_client_name text;

  v_document_no text;

  v_movement_id text;

  v_transaction_id text;

  v_product_code text;

  v_product_name text;



  /* =======================================================
     PAYMENT ID
     ======================================================= */

  v_payment_id text;

  v_next integer;


begin


  /* =======================================================
     ACCOUNTING ACCESS

     Settlement is an Accounting action,
     not an Inventory action.
     ======================================================= */

  if
    not public.bb_is_active_user()
  then

    raise exception
      'BIG BROTHER access denied';

  end if;


  if
    not public.bb_has_module_access(
      'expenses',
      'edit'
    )
  then

    raise exception
      'Recovery settlement requires Expenses edit access';

  end if;



  /* =======================================================
     VALIDATE INPUT
     ======================================================= */

  if
    v_recovery_item_id
    is null
  then

    raise exception
      'Recovery Item is required';

  end if;


  if
    v_payment_date
    is null
  then

    raise exception
      'Settlement Date is required';

  end if;


  if
    v_currency not in (
      'USD',
      'KHR'
    )
  then

    raise exception
      'Currency must be USD or KHR';

  end if;


  if
    v_payment_amount
    <=
    0
  then

    raise exception
      'Settlement Amount must be greater than zero';

  end if;


  if
    v_payment_method
    is null
  then

    raise exception
      'Settlement Method is required';

  end if;


  if
    v_currency =
      'KHR'

    and

    v_exchange_rate
    <=
    0
  then

    raise exception
      'Exchange Rate is required for KHR settlement';

  end if;



  /* =======================================================
     LOCK RECOVERY WORK ITEM
     ======================================================= */

  select

    r.recovery_value,

    r.recovered_amount_usd,

    r.client_id,

    r.client_name_snapshot,

    r.recovery_document_no,

    r.clearance_movement_id,

    r.clearance_transaction_id,

    r.product_code,

    r.product_name_snapshot

  into

    v_recovery_value,

    v_recovered_before,

    v_client_id,

    v_client_name,

    v_document_no,

    v_movement_id,

    v_transaction_id,

    v_product_code,

    v_product_name

  from
    public.stock_damage_recovery_items r

  where
    r.recovery_item_id =
      v_recovery_item_id

  for update;


  if
    not found
  then

    raise exception
      'Recovery Item % was not found',
      v_recovery_item_id;

  end if;



  /* =======================================================
     OUTSTANDING BEFORE
     ======================================================= */

  v_recovered_before :=
    coalesce(
      v_recovered_before,
      0
    );


  v_outstanding_before :=

    greatest(

      coalesce(
        v_recovery_value,
        0
      )

      -

      v_recovered_before,

      0

    );


  if
    v_outstanding_before
    <=
    0.005
  then

    raise exception
      'Recovery Item % is already fully settled',
      v_recovery_item_id;

  end if;



  /* =======================================================
     USD EQUIVALENT
     ======================================================= */

  if
    v_currency =
      'KHR'
  then

    v_payment_amount_usd :=

      round(
        v_payment_amount
        /
        v_exchange_rate,
        2
      );

  else

    v_exchange_rate :=
      1;


    v_payment_amount_usd :=

      round(
        v_payment_amount,
        2
      );

  end if;



  /* =======================================================
     PREVENT OVERPAYMENT
     ======================================================= */

  if

    v_payment_amount_usd

    >

    v_outstanding_before
    +
    0.005

  then

    raise exception
      'Settlement $% exceeds outstanding recovery $%',
      round(
        v_payment_amount_usd,
        2
      ),
      round(
        v_outstanding_before,
        2
      );

  end if;



  /* =======================================================
     CREATE PAYMENT ID
     ======================================================= */

  perform
    pg_advisory_xact_lock(
      hashtext(
        'BIG_BROTHER_DAMAGE_RECOVERY_PAYMENT_ID'
      )
    );


  select

    coalesce(

      max(

        nullif(

          regexp_replace(
            recovery_payment_id,
            '\D',
            '',
            'g'
          ),

          ''

        )::integer

      ),

      0

    )

    +

    1

  into
    v_next

  from
    public.stock_damage_recovery_payments;


  v_payment_id :=

    'DRECPAY-'

    ||

    lpad(
      v_next::text,
      6,
      '0'
    );



  /* =======================================================
     INSERT APPEND-ONLY SETTLEMENT
     ======================================================= */

  insert into
  public.stock_damage_recovery_payments (

    recovery_payment_id,

    recovery_item_id,

    payment_date,

    currency,

    exchange_rate,

    payment_amount,

    payment_amount_usd,

    payment_method,

    reference_no,

    note,

    created_by

  )

  values (

    v_payment_id,

    v_recovery_item_id,

    v_payment_date,

    v_currency,

    v_exchange_rate,

    v_payment_amount,

    v_payment_amount_usd,

    v_payment_method,

    v_reference_no,

    v_note,

    auth.uid()

  );



  /* =======================================================
     CALCULATE NEW BALANCE
     ======================================================= */

  v_recovered_after :=

    least(

      v_recovered_before
      +
      v_payment_amount_usd,

      v_recovery_value

    );


  v_outstanding_after :=

    greatest(

      v_recovery_value
      -
      v_recovered_after,

      0

    );


  v_status_after :=

    case

      when
        v_outstanding_after
        <=
        0.005

      then
        'SETTLED'


      when
        v_recovered_after
        >
        0.005

      then
        'PARTIAL'


      else
        'PENDING'

    end;



  /* =======================================================
     UPDATE RECOVERY SUMMARY
     ======================================================= */

  update
    public.stock_damage_recovery_items

  set

    recovered_amount_usd =
      v_recovered_after,

    status =
      v_status_after,

    updated_at =
      now()

  where
    recovery_item_id =
      v_recovery_item_id;



  /* =======================================================
     RESPONSE
     ======================================================= */

  return

    jsonb_build_object(

      'success',
      true,

      'version',
      'DAMAGE-RECOVERY-SETTLEMENT-V1',

      'paymentId',
      v_payment_id,

      'recoveryItemId',
      v_recovery_item_id,

      'movementId',
      v_movement_id,

      'transactionId',
      v_transaction_id,

      'clientId',
      coalesce(
        v_client_id,
        ''
      ),

      'clientName',
      coalesce(
        v_client_name,
        ''
      ),

      'recoveryDocumentNo',
      coalesce(
        v_document_no,
        ''
      ),

      'productCode',
      coalesce(
        v_product_code,
        ''
      ),

      'productName',
      coalesce(
        v_product_name,
        ''
      ),

      'currency',
      v_currency,

      'exchangeRate',
      v_exchange_rate,

      'paymentAmount',
      round(
        v_payment_amount,
        2
      ),

      'paymentAmountUSD',
      round(
        v_payment_amount_usd,
        2
      ),

      'recoveryValue',
      round(
        v_recovery_value,
        2
      ),

      'recoveredBefore',
      round(
        v_recovered_before,
        2
      ),

      'recoveredAfter',
      round(
        v_recovered_after,
        2
      ),

      'outstandingAfter',
      round(
        v_outstanding_after,
        2
      ),

      'status',
      v_status_after

    );


end;

$function$
