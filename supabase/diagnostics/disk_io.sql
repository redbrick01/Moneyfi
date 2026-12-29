-- Compare two samples from the same statistics window. No SQL text or arguments.
select now() as sampled_at, i.stats_reset, s.queryid,
  case when s.query like 'WITH pgrst_source%' then
      substring(s.query from '"public"."([a-z_]+)"')
    when s.query ilike '%cron.job_run_details%' then 'cron_history'
    else 'other' end as operation,
  s.calls, s.shared_blks_read, s.shared_blks_dirtied, s.shared_blks_written,
  s.temp_blks_written, s.wal_bytes
from extensions.pg_stat_statements s cross join extensions.pg_stat_statements_info i
where s.dbid = (select oid from pg_database where datname = current_database())
  and (s.shared_blks_dirtied + s.shared_blks_read + s.temp_blks_written > 0)
order by s.shared_blks_dirtied + s.shared_blks_read + s.temp_blks_written desc
limit 20;
