#!/usr/bin/env bash
# Posts a short-lived test alert to Alertmanager, so its Discord route can be checked end to end.
set -euo pipefail

url=${ALERTMANAGER_URL:-http://127.0.0.1:9093}
minutes=${TEST_ALERT_MINUTES:-2}
source_vm=${TEST_ALERT_SOURCE:-$(hostname -s)}

if [[ ! $minutes =~ ^[1-9][0-9]*$ ]]; then
  echo "::error::TEST_ALERT_MINUTES '$minutes' is not a whole number of minutes, such as 2." >&2
  exit 1
fi

ends="$(python3 -c 'import datetime, sys
t = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(minutes=int(sys.argv[1]))
print(t.strftime("%Y-%m-%dT%H:%M:%SZ"))' "$minutes")"

payload="$(python3 -c 'import json, sys
vm, ends = sys.argv[1], sys.argv[2]
print(json.dumps([{
    "labels": {"alertname": "PipelineTestAlert", "severity": "info", "track": "test", "vm": vm},
    "annotations": {
        "summary": f"Test alert from {vm}",
        "description": f"Sent by scripts/send-test-alert.sh to check the Discord route. It resolves at {ends}.",
    },
    "endsAt": ends,
}]))' "$source_vm" "$ends")"

if [[ -n ${TEST_ALERT_DRY_RUN:-} ]]; then
  printf '%s\n' "$payload"
  exit 0
fi

if ! curl -fsS -o /dev/null -X POST "$url/api/v2/alerts" -H 'Content-Type: application/json' -d "$payload"; then
  echo "::error::Alertmanager at $url refused the test alert. Check that the monitoring stack is up with docker compose ps." >&2
  exit 1
fi
echo "Sent PipelineTestAlert from $source_vm to $url. Discord shows it after the 30-second group wait and marks it resolved at $ends."
