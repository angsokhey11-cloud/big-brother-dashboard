CREATE OR REPLACE FUNCTION public.bb_stock_damage_post_inventory_writeoff(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

declare


  /* =======================================================
     INPUT
     ======================================================= */

  v_transaction_id text :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'transactionId',
          ''
        )
      ),
      ''
    );


  v_writeoff_date date :=
    nullif(
      trim(
        coalesce(
          p_payload ->> 'writeoffDate',
          ''
        )
      ),
      ''
    )::date;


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
     STOCK SOURCE
     ======================================================= */

  v_movement_id text;

  v_activity_date date;

  v_product_code text;

  v_product_name text;

  v_unit text;

  v_qty numeric;

  v_unit_cost numeric;

  v_writeoff_value numeric;



  /* =======================================================
     WRITE-OFF
     ======================================================= */

  v_writeoff_id text;

  v_writeoff_next integer;



  /* =======================================================
     EXPENSE
     ======================================================= */

  v_expense_id text;

  v_expense_next integer;

  v_category_id text;

  v_expense_note text;


begin


  /* =======================================================
     ACCESS
     ADMIN POST ONLY
     ======================================================= */

  if
    not public.bb_is_active_user()
  then

    raise exception
      'BIG BROTHER access denied';

  end if;


  if
    not public.bb_is_admin()
  then

    raise exception
      'Admin access is required to Post Inventory Write-Off';

  end if;



  /* =======================================================
     VALIDATION
     ======================================================= */

  if
    v_transaction_id is null
  then

    raise exception
      'Clearance Transaction is required';

  end if;


  if
    v_writeoff_date is null
  then

    raise exception
      'Inventory Write-Off Date is required';

  end if;



  /* =======================================================
     PREVENT DUPLICATE
     ======================================================= */

  if exists (

    select
      1

    from
      public.stock_damage_inventory_writeoffs w

    where
      w.clearance_transaction_id =
        v_transaction_id

  )
  then

    raise exception
      'Inventory Write-Off already posted for transaction %',
      v_transaction_id;

  end if;



  /* =======================================================
     LOCK + VALIDATE SOURCE CLEARANCE
     ======================================================= */

  select

    a.movement_id,

    a.activity_date,

    a.product_code,

    coalesce(
      a.product_name_snapshot,
      a.product_code
    ),

    coalesce(
      a.unit_snapshot,
      ''
    ),

    a.qty,

    coalesce(
      a.unit_cost,
      0
    ),

    round(

      coalesce(

        a.line_value,

        a.qty
        *
        coalesce(
          a.unit_cost,
          0
        )

      ),

      2

    )

  into

    v_movement_id,

    v_activity_date,

    v_product_code,

    v_product_name,

    v_unit,

    v_qty,

    v_unit_cost,

    v_writeoff_value

  from
    public.stock_activity a

  where

    a.transaction_id =
      v_transaction_id

    and

    upper(
      coalesce(
        a.movement_type,
        ''
      )
    ) =
      'DAMAGE_CLEAR'

    and

    a.damage_clearance_type =
      'DEDUCT_AS_COST'

  for update;


  if
    not found
  then

    raise exception
      'Deduct as Cost clearance transaction % was not found',
      v_transaction_id;

  end if;


  if
    coalesce(
      v_writeoff_value,
      0
    )
    <=
    0
  then

    IF v_writeoff_value=0 THEN RETURN public.bb_stock_damage_post_zero_writeoff_v1(p_payload); END IF;
    raise exception 'Inventory Write-Off Value must be greater than zero';

  end if;



  /* =======================================================
     FIND CATEGORY = INVENTORY WRITE-OFF
     ======================================================= */

  select
    c.expense_category_id

  into
    v_category_id

  from
    public.expense_categories c

  where

    lower(
      trim(
        c.category_name
      )
    ) =
      'inventory write-off'

    and

    c.active =
      true

  limit
    1;


  if
    v_category_id is null
  then

    raise exception
      'Active Expense Category Inventory Write-Off was not found';

  end if;



  /* =======================================================
     GENERATE WRITE-OFF ID
     ======================================================= */

  perform
    pg_advisory_xact_lock(
      hashtext(
        'BIG_BROTHER_INVENTORY_WRITEOFF_ID'
      )
    );


  select

    coalesce(

      max(

        nullif(

          regexp_replace(
            writeoff_id,
            '[^0-9]',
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
    v_writeoff_next

  from
    public.stock_damage_inventory_writeoffs;


  v_writeoff_id :=

    'IWO-'

    ||

    lpad(
      v_writeoff_next::text,
      6,
      '0'
    );



  /* =======================================================
     GENERATE EXPENSE ID
     ======================================================= */

  perform
    pg_advisory_xact_lock(
      hashtext(
        'BIG_BROTHER_EXPENSE_ID'
      )
    );


  select

    coalesce(

      max(

        nullif(

          regexp_replace(
            expense_id,
            '[^0-9]',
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
    v_expense_next

  from
    public.expenses;


  v_expense_id :=

    'EXP-'

    ||

    lpad(
      v_expense_next::text,
      6,
      '0'
    );



  /* =======================================================
     AUDIT NOTE
     ======================================================= */

  v_expense_note :=

    'Auto-posted from Inventory Write-Off '

    ||

    v_writeoff_id

    ||

    ' | Stock Movement '

    ||

    v_movement_id

    ||

    ' | Clearance '

    ||

    v_transaction_id

    ||

    ' | Product '

    ||

    v_product_name

    ||

    ' | Qty '

    ||

    v_qty::text;


  if
    v_reference_no is not null
  then

    v_expense_note :=

      v_expense_note

      ||

      ' | Source Ref '

      ||

      v_reference_no;

  end if;


  if
    v_note is not null
  then

    v_expense_note :=

      v_expense_note

      ||

      ' | '

      ||

      v_note;

  end if;



  /* =======================================================
     CREATE EXPENSE

     Type        = OPERATING EXPENSE
     Category    = Inventory Write-Off
     Description = Inventory Write-Off

     NON-CASH:
     Paid Amount = 0
     Balance     = 0
     ======================================================= */

  insert into
  public.expenses (

    expense_id,

    expense_date,

    expense_type,

    expense_category_id,

    category_name_snapshot,

    payee_id,

    payee_name_snapshot,

    description,

    currency,

    exchange_rate,

    amount,

    amount_usd,

    payment_method,

    reference_no,

    due_date,

    status,

    paid_amount,

    balance,

    note

  )

  values (

    v_expense_id,

    v_writeoff_date,

    'OPERATING EXPENSE',

    v_category_id,

    'Inventory Write-Off',

    null,

    null,

    'Inventory Write-Off',

    'USD',

    1,

    v_writeoff_value,

    v_writeoff_value,

    null,

    v_writeoff_id,

    null,

    'POSTED',

    0,

    0,

    v_expense_note

  );



  /* =======================================================
     CREATE WRITE-OFF REGISTER
     ======================================================= */

  insert into
  public.stock_damage_inventory_writeoffs (

    writeoff_id,

    clearance_movement_id,

    clearance_transaction_id,

    writeoff_date,

    product_code,

    product_name_snapshot,

    unit_snapshot,

    writeoff_qty,

    unit_cost,

    writeoff_value,

    currency,

    status,

    reference_no,

    note,

    created_by,

    expense_id

  )

  values (

    v_writeoff_id,

    v_movement_id,

    v_transaction_id,

    v_writeoff_date,

    v_product_code,

    v_product_name,

    v_unit,

    v_qty,

    v_unit_cost,

    v_writeoff_value,

    'USD',

    'POSTED',

    v_reference_no,

    v_note,

    auth.uid(),

    v_expense_id

  );



  /* =======================================================
     RESPONSE
     ======================================================= */

  return

    jsonb_build_object(

      'success',
      true,

      'version',
      'INVENTORY-WRITEOFF-V3',

      'writeoffId',
      v_writeoff_id,

      'expenseId',
      v_expense_id,

      'transactionId',
      v_transaction_id,

      'movementId',
      v_movement_id,

      'writeoffDate',
      v_writeoff_date::text,

      'productCode',
      v_product_code,

      'productName',
      v_product_name,

      'qty',
      round(
        v_qty,
        6
      ),

      'unit',
      v_unit,

      'unitCost',
      round(
        v_unit_cost,
        6
      ),

      'writeoffValue',
      round(
        v_writeoff_value,
        2
      ),

      'writeoffStatus',
      'POSTED',

      'expenseType',
      'OPERATING EXPENSE',

      'expenseCategory',
      'Inventory Write-Off',

      'expenseDescription',
      'Inventory Write-Off',

      'expenseStatus',
      'POSTED'

    );


end;

$function$
