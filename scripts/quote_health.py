"""Read one day of quote metadata. Print aggregates only, without saving raw logs."""
import json
import math
import platform
import subprocess
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REMOTE = "--remote=oeweumxfabobwlhzrzqk"


def cli(*args):
    # Rosetta Python may launch the x64 slice of Node with an arm64 npm install.
    command = [str(ROOT / "scripts/supabase")]
    native = ROOT / "tools/supabase-cli/node_modules/@supabase/cli-darwin-arm64/bin/supabase"
    if platform.system() == "Darwin" and platform.machine() == "x86_64" and native.is_file():
        command = [str(native)]
    result = subprocess.run(
        [*command, *args], cwd=ROOT, stdout=subprocess.PIPE,
        check=True, text=True, timeout=90,
    )
    return json.loads(result.stdout)


def logs(sql):
    return cli("logs", REMOTE, "--since", "24h", "--output-format", "json", "--sql", sql)


def stats(values):
    if not values:
        return {"n": 0}
    ordered = sorted(values)
    return {"n": len(values), "p50_ms": ordered[len(values)//2],
            "p95_ms": ordered[math.ceil(len(values)*0.95)-1],
            "ge_5s": sum(v >= 5000 for v in values)}


def summarize(events):
    groups = defaultdict(list)
    ops = defaultdict(list)
    retries = Counter()
    refresh = [(e["start_ms"], e["start_ms"] + e["total_ms"])
               for e in events if e["mode"] == "refresh"]
    for event in events:
        mode = event["mode"]
        groups[mode].append(event)
        if mode == "read":
            concurrent = any(a <= event["start_ms"] < b for a, b in refresh)
            groups["during_refresh" if concurrent else "outside_refresh"].append(event)
        for call in event["calls"]:
            ops[call["op"]].append(call["ms"])
            if call["attempt"] > 1:
                retries[call["op"]] += 1
    return {
        "requests": {name: {
            "total": stats([e["total_ms"] for e in rows]),
            "auth": stats([e["auth_ms"] for e in rows]),
            "db": stats([sum(c["ms"] for c in e["calls"]) for e in rows]),
        } for name, rows in groups.items()},
        "db_attempts": {op: stats(ms) for op, ms in ops.items()},
        "retries": dict(retries),
    }


if __name__ == "__main__":
    statuses = logs("""select log_attributes['version'] as version,
        log_attributes['response.status_code'] as status, count() as calls
        from logs where source='function_edge_logs'
        and log_attributes['request.pathname']='/functions/v1/update-holding-prices'
        group by version,status order by version,status""")
    rows = logs("""select event_message as msg from logs where source='function_logs'
        and startsWith(event_message,'quote_db_timing ') order by timestamp desc limit 1000""")
    events = [json.loads(row["msg"].split(" ", 1)[1]) for row in rows]
    report = summarize(events)
    report["http"] = statuses
    report["timing_limit_reached"] = len(rows) >= 1000
    report["timeouts"] = logs("""select count() as n from logs where source='function_logs'
        and startsWith(event_message,'quote_db_failure') and position(event_message,'timeout: true')>0""")
    print(json.dumps(report, ensure_ascii=False), flush=True)
    io = cli("db", "query", REMOTE, "--read-only", "--file", "supabase/diagnostics/disk_io.sql")
    print(json.dumps({"io_cumulative": [r for r in io["rows"] if r["operation"] in
        ("apply_holding_quote_batch", "acquire_holding_quote_refresh", "cron_history")]}))
