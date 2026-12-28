-- Candidate only; register inactive. Final rollout activates exactly this
-- Admin-only route after backend writer/reconciliation release acceptance.
insert into public.app_module_catalog(
 module_key,module_group,module_name,description,sort_order,allow_create,allow_edit,allow_approve,admin_only,active,
 permission_level,parent_module_key,route_key,route_action,menu_path,manager_visible,backend_module_keys)
 values('route.admin-accounting-periods','Administration','Accounting Periods','Close and reopen reconciled accounting periods',808,false,true,true,true,false,
 'SUBMENU','admin_work','admin-accounting-periods','view','Admin Work › Staff & Management › Accounting Periods',true,array['admin_work']::text[]);
