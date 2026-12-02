do $test$
declare a uuid;l text;p text;d date:=(now() at time zone 'Asia/Phnom_Penh')::date;r uuid:=gen_random_uuid();n uuid:=gen_random_uuid();c uuid;v text;qty numeric;blocked boolean:=false;
begin
 begin
 select user_id into a from public.app_users where active and lower(role)='admin' limit 1;
 select location_code into l from public.locations where active and not exists(select 1 from public.physical_stock_reports_v2 r where r.location_code=locations.location_code) limit 1;
 select product_code into p from public.products where active and track_stock limit 1;
 if a is null or l is null or p is null then raise exception 'Missing test prerequisites';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 perform public.bb_psc_open_v2(r,l,d,jsonb_build_object(p,100));
 v:=public.bb_psc_version_v2(r,d);
 perform public.bb_psc_close_only_v2(r,l,v);
 if exists(select 1 from public.physical_stock_reports_v2 where location_code=l and closed_at is null) then raise exception 'Close only created active report';end if;
 if (select (closing->>p)::numeric from public.physical_stock_reports_v2 where id=r) is distinct from 100::numeric then raise exception 'Closed snapshot wrong';end if;
 if public.bb_psc_close_only_v2(r,l,v)<>r then raise exception 'Retry failed';end if;
 begin perform public.bb_psc_open_v2(gen_random_uuid(),l,d-1,jsonb_build_object(p,1));exception when others then if sqlerrm like 'Opening date cannot%' then blocked:=true;else raise;end if;end;
 if not blocked then raise exception 'Backdated opening accepted';end if;
 perform public.bb_psc_open_v2(n,l,d,jsonb_build_object(p,25));
 select opening into qty from public.bb_psc_summary_v2(n,d) where product_code=p;
 if qty is distinct from 25::numeric then raise exception 'New opening wrong';end if;
 blocked:=false;begin perform public.bb_psc_open_v2(gen_random_uuid(),l,d,jsonb_build_object(p,1));exception when others then if sqlerrm like 'Opening already%' then blocked:=true;else raise;end if;end;
 if not blocked then raise exception 'Duplicate active opening accepted';end if;
 c:=public.bb_psc_close_v2(n,l,public.bb_psc_version_v2(n,d));
 select opening into qty from public.bb_psc_summary_v2(c,d) where product_code=p;
 if qty is distinct from 25::numeric then raise exception 'Carry forward regression';end if;
 blocked:=false;begin perform public.bb_psc_close_only_v2(n,l,v);exception when others then if sqlerrm like 'Report already closed with carry forward%' then blocked:=true;else raise;end if;end;
 if not blocked then raise exception 'Contradictory retry allowed';end if;
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('request.jwt.claim.sub'),'role','authenticated')::text,true);
 blocked:=false;begin perform public.bb_psc_close_only_v2(c,l,public.bb_psc_version_v2(c,d));exception when others then if sqlerrm='Close report permission required' then blocked:=true;else raise;end if;end;
 if not blocked then raise exception 'Unauthorized closing allowed';end if;
 raise exception using errcode='PZ001',message='Rollback successful test';
 exception when sqlstate 'PZ001' then null;
 end;
end $test$;
