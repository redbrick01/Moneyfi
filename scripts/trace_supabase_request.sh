#!/bin/bash
set -eu
if [[ $# != 1 || ! $1 =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]]; then
  echo 'Usage: scripts/trace_supabase_request.sh <sb-request-id>' >&2
  exit 2
fi
# Restrict the output to metadata. Raw events can contain account information.
exec "$(dirname "$0")/supabase" logs --remote=oeweumxfabobwlhzrzqk --since 24h \
  --output-format json --sql "
    select timestamp, source
    from logs
    where log_attributes['request_id'] = lower('$1')
       or log_attributes['request.sb.request_id'] = lower('$1')
    order by timestamp limit 100"
