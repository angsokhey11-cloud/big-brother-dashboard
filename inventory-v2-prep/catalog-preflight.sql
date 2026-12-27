-- Read-only pre-install catalog lease; run BEFORE installing Inventory V2.
-- No customer, transaction or inventory data is returned.
begin read only;
with expected(schema_name,function_name,identity_args,source_md5) as (
  values
    ('public', 'bb_batch_return_stock_internal', '', '858bcd65fd777e63b93684a321670932'),
    ('public', 'bb_flow_save', 'p_payload jsonb', '931227453f3b4b2f86fb645cc21b3a16'),
    ('public', 'bb_invoice_reversal_direct_stock_v2_internal', '', '17757b25c78b1e2d8432da9a43dfd4eb'),
    ('public', 'bb_postclose_reversal_stock_v1', '', '8bd570a0d913c6846772aa1596ec15ec'),
    ('public', 'bb_purchase_edit_costs', 'p_purchase_id text, p_payload jsonb', '215c4b51af1fc09f38f1a56175384e6e'),
    ('public', 'bb_purchase_edit_save', 'p_purchase_id text, p_payload jsonb', '3aeb478b7fd7d4387504001dc865e48f'),
    ('public', 'bb_sales_history_cancel_invoice_v1', 'p_invoice_id text, p_preview_token text, p_confirm_invoice_no text, p_reason text', 'c27bbf37ff80ef0a9744b25d6fdaa139'),
    ('public', 'bb_sales_history_update_invoice_core_access_v1', 'p_payload jsonb', 'b9298cd9c9ec878ee13a632ae88cb452'),
    ('public', 'bb_salesman_report_batch_damage', 'p_payload jsonb', 'd0bf62bb90171bcdf2f3a850136a6795'),
    ('public', 'bb_stock_clear_customer_borrow', 'p_payload jsonb', '9b3282cda70941ec133f4b7542601713'),
    ('public', 'bb_stock_clear_damaged', 'p_payload jsonb', '44a626417c8f5ea8b25049493bd9d5b9'),
    ('public', 'bb_stock_clear_damaged_sources_v1', 'p_payload jsonb', '7080d9962627b117729a8769cdf479bd'),
    ('public', 'bb_stock_clear_damaged_v2', 'p_payload jsonb', '3c51ff3dd9ccdbaa1974b2f0fd4a9ad1'),
    ('public', 'bb_stock_edit_batch_header', 'p_payload jsonb', '8c4f74c65797f261fced46b8aa741f68'),
    ('public', 'bb_stock_edit_batch_items', 'p_payload jsonb', 'e8357fac1375834a8817e40088073952'),
    ('public', 'bb_stock_edit_batch_location', 'p_payload jsonb', '0e3915e8d9ac3ee80c71d285c95ea1d1'),
    ('public', 'bb_stock_invoice_line_after_insert', '', 'd939b59cd44810ec5f65c03e0a83b45d'),
    ('public', 'bb_stock_invoice_line_source_aware_after_insert', '', 'a2d90851a7b2d858a6300056b54a2726'),
    ('public', 'bb_stock_receive_damage_exchange', 'p_payload jsonb', '6548f260f14a5f28f0fdee0ea11d4d7a'),
    ('public', 'bb_stock_receive_reported_batch_damage', 'p_payload jsonb', 'df13ac87d5b0596a2723b51020387451'),
    ('public', 'bb_stock_save_adjustment', 'p_payload jsonb', '0433e7f0a6e44cb4f77342aef6fb5c86'),
    ('public', 'bb_stock_save_batch_reference_internal', 'p_payload jsonb, p_type text', '821a461e143fd54c9fb55ed99865f0df'),
    ('public', 'bb_stock_save_batch_stock_internal', 'p_payload jsonb', '4de14900bca1ab79340cb5c6ab84dfef'),
    ('public', 'bb_stock_save_batch_transfer_internal', 'p_payload jsonb', '2c88d88b63d91eb35be33e257e45cc00'),
    ('public', 'bb_stock_save_customer_borrow', 'p_payload jsonb', '1e88c647bee743a0a4efe33098b74828'),
    ('public', 'bb_stock_save_purchase_movement_v1', 'p_payload jsonb', '5bc64c160d2d06fdd1f82e0773cd4c99'),
    ('public', 'bb_stock_save_receive_client_internal', 'p_payload jsonb', '2a2d08e8bde1638a4a0e4bc3823f6d32'),
    ('public', 'bb_stock_save_warehouse_damage_sources_v1', 'p_payload jsonb', '6195cdc51922e2085084c6da919048f4'),
    ('public', 'bb_stock_save_warehouse_out_internal', 'p_payload jsonb, p_type text', '44c3da4a7bb4e293aef08f1075bae29c'),
    ('public', 'bb_stock_transfer_between_open_batches', 'p_payload jsonb', '2741590b4c9ba2f940d0462fa1a23ace')
), actual as (
  select n.nspname::text schema_name,p.proname::text function_name,
    pg_get_function_identity_arguments(p.oid) identity_args,
    md5(pg_get_functiondef(p.oid)) source_md5
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.prokind in ('f','p')
    and p.prosrc ~* '\m(insert\s+into|update|delete\s+from)\s+(public\s*\.\s*)?(stock_activity|stock_batch_items|bb_flow_expiry)\M'
)
select coalesce(e.schema_name,a.schema_name) schema_name,
 coalesce(e.function_name,a.function_name) function_name,
 coalesce(e.identity_args,a.identity_args) identity_args,
 case when e.function_name is null then 'NEW_WRITER'
      when a.function_name is null then 'MISSING_WRITER'
      when e.source_md5<>a.source_md5 then 'SOURCE_DRIFT'
      else 'MATCH' end status,
 e.source_md5 expected_md5,a.source_md5 live_md5
from expected e full join actual a using(schema_name,function_name,identity_args)
order by 1,2,3;
-- Additional authorized financial writers and read RPCs (not all have
-- direct physical INSERT statements, so the stock-writer scan above would
-- not discover them).
with expected(signature,source_md5) as (values
 ('public.bb_batch_return_allocate_internal()','30ebd17bd004a2c186b50dbcb95722a9'),
 ('public.bb_invoice_reversal_detail_by_id_v2(text)','85e452f9776dbf3cf395a82f221cbb9b'),
 ('public.bb_invoice_reversal_postclose_save_v1(jsonb)','eec0bec280e5f9fcfdb5d15c6cab8800'),
 ('public.bb_invoice_reversal_save_by_id_v2(jsonb)','fd03e3c3a2288a5fed4484c2226f9f4d'),
 ('public.bb_invoice_reversal_save(jsonb)','c0815c65f4bb028ac04c4688e2f4fc2c'),
 ('public.bb_invoice_reversal_save_v2(jsonb)','c2e01d1c6c269f88999a8379014132a9'),
 ('public.bb_sales_save_invoice_bundle_core_v1(jsonb,jsonb)','ae18d01de3b2a558bd7a9a55e7d0f890'),
 ('public.bb_sales_direct_stock_balances()','3c609c3a6582fe9332f018d8dd73d8b2')
), actual as (
 select signature,source_md5,md5(pg_get_functiondef(to_regprocedure(signature))) live_md5 from expected
)
select signature, case when live_md5 is null then 'MISSING'
 when source_md5<>live_md5 then 'SOURCE_DRIFT' else 'MATCH' end status,source_md5,live_md5
from actual order by signature;
select to_regnamespace('bb_inventory_v2') is null as candidate_not_installed;
rollback;
