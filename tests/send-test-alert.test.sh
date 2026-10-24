#!/usr/bin/env bash
# Tests for scripts/send-test-alert.sh.
set -u

root="$(cd "$(dirname "$0")/.." && pwd)"
script="$root/scripts/send-test-alert.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

fail_case() {
  echo "FAIL $1: $2"
  failures=$((failures + 1))
}

ok() { echo "ok   $1"; }

dry() {
  env -i PATH="$PATH" TEST_ALERT_DRY_RUN=1 "$@" "$script"
}

# A payload must be a JSON list with one alert carrying these labels and a future endsAt.
if dry TEST_ALERT_SOURCE=production >"$work/payload" 2>"$work/err" &&
  python3 - "$work/payload" <<'EOF'; then
import datetime, json, sys
alerts = json.load(open(sys.argv[1]))
assert isinstance(alerts, list) and len(alerts) == 1, alerts
a = alerts[0]
assert a["labels"] == {"alertname": "PipelineTestAlert", "severity": "info", "track": "test", "vm": "production"}, a["labels"]
assert "production" in a["annotations"]["summary"], a["annotations"]
ends = datetime.datetime.strptime(a["endsAt"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
left = (ends - datetime.datetime.now(datetime.timezone.utc)).total_seconds()
assert 60 < left <= 120, left
EOF
  ok "the payload names the VM and resolves in two minutes"
else
  fail_case "the payload names the VM and resolves in two minutes" "$(cat "$work/payload" "$work/err")"
fi

if dry TEST_ALERT_MINUTES=10 | grep -q '"endsAt"'; then
  ok "the lifetime can be set"
else
  fail_case "the lifetime can be set" "no endsAt"
fi

if dry TEST_ALERT_MINUTES= | grep -q '"endsAt"'; then
  ok "an empty lifetime uses the default"
else
  fail_case "an empty lifetime uses the default" "no endsAt"
fi

for bad in 0 1.5 ten; do
  if dry "TEST_ALERT_MINUTES=$bad" >/dev/null 2>"$work/err"; then
    fail_case "minutes '$bad' is refused" "exit 0"
  elif grep -q "whole number of minutes" "$work/err"; then
    ok "minutes '$bad' is refused with the rule"
  else
    fail_case "minutes '$bad' is refused" "$(cat "$work/err")"
  fi
done

# A refusing Alertmanager makes the script fail and say where it sent the alert.
port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
python3 - "$port" >/dev/null 2>&1 <<'EOF' &
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
posted = []
class H(BaseHTTPRequestHandler):
    def do_POST(self):
        posted.append(True)
        self.send_response(400)
        self.end_headers()
        self.wfile.write(b'{"message":"bad alert"}')
    def log_message(self, *a):
        pass
# Serve until the POST arrives; the readiness probe's empty connection must not end the server.
server = HTTPServer(("127.0.0.1", int(sys.argv[1])), H)
while not posted:
    server.handle_request()
EOF
server=$!
for _ in $(seq 1 20); do
  python3 -c "import socket,sys; socket.create_connection(('127.0.0.1', int(sys.argv[1])), 0.2)" "$port" 2>/dev/null && break
  sleep 0.1
done
if env -i PATH="$PATH" ALERTMANAGER_URL="http://127.0.0.1:$port" "$script" >/dev/null 2>"$work/err"; then
  fail_case "a refused alert fails" "exit 0"
elif grep -q "127.0.0.1:$port refused the test alert" "$work/err"; then
  ok "a refused alert fails with where it was sent"
else
  fail_case "a refused alert fails" "$(cat "$work/err")"
fi
wait "$server" 2>/dev/null

if [[ $failures -ne 0 ]]; then
  echo "$failures failing case(s)"
  exit 1
fi
echo "all cases pass"
