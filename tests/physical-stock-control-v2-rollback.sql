-- Run after migration, before enabling staff. All writes roll back.
begin;
do $test$
declare a uuid;l text;p text;d date:=(now() at time zone 'Asia/Phnom_Penh')::date;r uuid:=gen_random_uuid();n uuid;k uuid:=gen_random_uuid();v text;qty numeric;blocked boolean:=false;b jsonb;
begin
 select user_id into a from public.app_users where active and lower(role)='admin' limit 1;
 select location_code into l from public.locations where active and not exists(select 1 from public.physical_stock_reports_v2 r where r.location_code=locations.location_code) limit 1;
 select product_code into p from public.products where active and track_stock limit 1;
 if a is null or l is null or p is null then raise exception 'No unused location or test prerequisites';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 perform public.bb_psc_open_v2(r,l,d-1,jsonb_build_object(p,100));
 perform public.bb_psc_save_v2(r,gen_random_uuid(),l,d,'out','Rollback test',jsonb_build_array(jsonb_build_object('product_code',p,'qty',30)));
 perform public.bb_psc_save_v2(r,gen_random_uuid(),l,d,'in','Rollback test',jsonb_build_array(jsonb_build_object('product_code',p,'qty',5)));
 perform public.bb_psc_save_v2(r,gen_random_uuid(),l,d,'add','Rollback test',jsonb_build_array(jsonb_build_object('product_code',p,'qty',50)));
 select closing into qty from public.bb_psc_summary_v2(r,d) where product_code=p;
 if qty is distinct from 125::numeric then raise exception 'Remaining incorrect';end if;
 v:=public.bb_psc_version_v2(r,d);
 perform public.bb_psc_count_v2(r,k,l,d,v,jsonb_build_object(p,120),'Rollback mismatch');
 select closing into qty from public.bb_psc_summary_v2(r,d) where product_code=p;
 if qty is distinct from 125::numeric then raise exception 'Verification changed balance';end if;
 n:=public.bb_psc_close_v2(r,l,v);
 if public.bb_psc_close_v2(r,l,v)<>n then raise exception 'Close retry duplicated report';end if;
 select opening into qty from public.bb_psc_summary_v2(n,d) where product_code=p;
 if qty is distinct from 125::numeric then raise exception 'Carry forward incorrect';end if;
 begin perform public.bb_psc_save_v2(r,gen_random_uuid(),l,d,'in','Rollback test',jsonb_build_array(jsonb_build_object('product_code',p,'qty',1)));exception when others then if sqlerrm like 'Report closed%' then blocked:=true;else raise;end if;end;
 if not blocked then raise exception 'Closed report accepted write';end if;
 perform public.bb_psc_save_v2(n,gen_random_uuid(),l,d,'out','Rollback test',jsonb_build_array(jsonb_build_object('product_code',p,'qty',5)));
 select closing into qty from public.bb_psc_summary_v2(n,d) where product_code=p;
 if qty is distinct from 120::numeric then raise exception 'New report incorrect';end if;
 select closing into qty from public.bb_psc_summary_v2(r,d) where product_code=p;
 if qty is distinct from 125::numeric then raise exception 'Closed balance changed';end if;
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('request.jwt.claim.sub'),'role','authenticated')::text,true);
 blocked:=false;begin perform public.bb_psc_report_v2(l,r,d);exception when others then if sqlerrm='Access denied' then blocked:=true;else raise;end if;end;
 if not blocked then raise exception 'Unauthorized read';end if;
end $test$;
rollback;
select 'PASS: opening, movements, verification isolation, rollover, retry, closed protection, access' as result;