-- Public market data only. Never cache a user's holdings or session.
create table portfolio_internal.kis_close_pages (
  instrument text not null,
  first_day date not null,
  last_day date not null,
  prices jsonb not null check (jsonb_typeof(prices) = 'object'),
  fetched_at timestamptz not null default now(),
  expires_at timestamptz not null,
  primary key (instrument, last_day, first_day),
  check (first_day <= last_day)
);
alter table portfolio_internal.kis_close_pages enable row level security;
revoke all on portfolio_internal.kis_close_pages from public, anon, authenticated;
grant select, insert, update, delete on portfolio_internal.kis_close_pages to service_role;
create index kis_close_pages_expiry on portfolio_internal.kis_close_pages(expires_at);

create function public.store_kis_close_page(
  p_instrument text, p_first date, p_last date, p_prices jsonb
) returns void language sql security invoker set search_path = '' as $$
  insert into portfolio_internal.kis_close_pages
    (instrument, first_day, last_day, prices, expires_at)
  values (p_instrument, p_first, p_last, p_prices,
    now() + case when p_last >= (now() at time zone 'UTC')::date - 2
      then interval '10 minutes' else interval '7 days' end)
  on conflict (instrument, last_day, first_day) do update
    set prices = excluded.prices, fetched_at = excluded.fetched_at, expires_at = excluded.expires_at;
  delete from portfolio_internal.kis_close_pages where expires_at <= now();
$$;

-- Return only the continuous suffix ending at the requested day. A gap
-- must move the client's cursor to the missing dates, never skip them.
create function public.read_kis_close_pages(p_instrument text, p_first date, p_last date)
returns jsonb language sql stable security invoker set search_path = '' as $$
  with pages as materialized (
    select first_day, last_day, prices, fetched_at
    from portfolio_internal.kis_close_pages
    where instrument = p_instrument and expires_at > now()
      and last_day >= p_first and first_day <= p_last
    order by last_day desc, first_day asc limit 64
  ), spans as (
    select unnest(range_agg(daterange(first_day, last_day, '[]'))) as span from pages
  ), coverage as (
    select greatest(lower(span), p_first) as start_day from spans where span @> p_last
  )
  select jsonb_build_object('complete', start_day = p_first,
    'prices', jsonb_object_agg(item.key, item.value order by fetched_at))
  from coverage join pages on last_day >= start_day
  cross join lateral jsonb_each(prices) as item
  where item.key between to_char(start_day, 'YYYYMMDD') and to_char(p_last, 'YYYYMMDD')
  group by start_day;
$$;
revoke all on function public.store_kis_close_page(text,date,date,jsonb),
  public.read_kis_close_pages(text,date,date) from public, anon, authenticated;
grant execute on function public.store_kis_close_page(text,date,date,jsonb),
  public.read_kis_close_pages(text,date,date) to service_role;
