begin;
set local role service_role;
do $$
declare
  k text := 'TEST:' || gen_random_uuid();
  result jsonb;
begin
  if has_function_privilege('anon','public.read_kis_close_pages(text,date,date)','execute')
    or has_function_privilege('authenticated','public.store_kis_close_page(text,date,date,jsonb)','execute')
    then raise exception 'Cache permissions'; end if;
  perform public.store_kis_close_page(k,'20260101','20260103','{"20260101":"10","20260102":"11"}');
  perform public.store_kis_close_page(k,'20260105','20260107','{"20260105":"12","20260106":"13"}');
  result := public.read_kis_close_pages(k,'20260101','20260107');
  if result is distinct from '{"complete":false,"prices":{"20260105":"12","20260106":"13"}}'::jsonb
    then raise exception 'Skipped gap %',result; end if;
  perform public.store_kis_close_page(k,'20260104','20260105','{"20260105":"12"}');
  result := public.read_kis_close_pages(k,'20260102','20260105');
  if result is distinct from '{"complete":true,"prices":{"20260102":"11","20260105":"12"}}'::jsonb
    then raise exception 'Merge failed %',result; end if;
  if public.read_kis_close_pages(k,'20260101','20260108') is not null
    then raise exception 'Missing end'; end if;
  update portfolio_internal.kis_close_pages set expires_at = now() where instrument=k;
  if public.read_kis_close_pages(k,'20260101','20260107') is not null
    then raise exception 'Expired data'; end if;
end $$;
rollback;
