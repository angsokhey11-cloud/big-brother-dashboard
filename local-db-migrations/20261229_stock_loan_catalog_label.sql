-- Display-only terminology alignment; route key, grants and business records are unchanged.
update public.app_module_catalog
set module_name = 'Outstanding Stock Loan', menu_path = 'Stock › Outstanding Stock Loan', updated_at = now()
where module_key = 'route.stock-pending-borrow' and route_key = 'stock-pending-borrow'
  and module_name = 'Pending Borrowed Stock';
