-- Keep existing commands and roles. Evaluate the caller once per statement.
set local lock_timeout = '2s';

alter policy asset_allocation_targets_own_rows on public.asset_allocation_targets
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

alter policy assets_own_rows on public.assets
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

alter policy cash_accounts_own_rows on public.cash_accounts
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

alter policy daily_portfolio_snapshot_cash_accounts_own_rows on public.daily_portfolio_snapshot_cash_accounts
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

alter policy daily_portfolio_snapshot_holding_items_own_rows on public.daily_portfolio_snapshot_holding_items
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

alter policy daily_portfolio_snapshot_items_own_rows on public.daily_portfolio_snapshot_items
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

alter policy daily_portfolio_snapshots_own_rows on public.daily_portfolio_snapshots
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

alter policy holdings_own_rows on public.holdings
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

alter policy snapshot_notes_own_rows on public.snapshot_notes
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

alter policy transaction_events_own_rows on public.transaction_events
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

alter policy transaction_lines_own_rows on public.transaction_lines
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

alter policy "Users can read own diagnosis history" on public.portfolio_diagnosis_history
  using ((select auth.uid()) = user_id);

-- The trigger only calls pg_catalog.now().
alter function public.set_updated_at() set search_path = '';

-- The primary key already enforces the same uniqueness.
do $$
begin
  if pg_get_constraintdef((select oid from pg_constraint
      where conrelid = 'public.snapshot_notes'::regclass and contype = 'p'))
      is distinct from 'PRIMARY KEY (user_id, snapshot_date)' then
    raise exception 'Unexpected snapshot_notes primary key';
  end if;
end
$$;

drop index public.snapshot_notes_user_date_idx;
