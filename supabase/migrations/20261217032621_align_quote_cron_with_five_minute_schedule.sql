-- The legacy job name says 10 min. Production runs every 5 min.
-- Keep rebuilds from reverting to the 1-minute schedule in 20261126124149.
select cron.alter_job(job_id := jobid, schedule := '*/5 * * * *')
from cron.job
where jobname = 'update-holding-prices-every-10-min'
  and schedule = '* * * * *';
