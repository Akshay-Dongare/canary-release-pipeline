#!/usr/bin/env bash
# Tests for scripts/release/notify-discord.sh.
set -u

root="$(cd "$(dirname "$0")/.." && pwd)"
script="$root/scripts/release/notify-discord.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

fail_case() {
  echo "FAIL $1: $2"
  failures=$((failures + 1))
}

ok() { echo "ok   $1"; }

printf 'Canary analysis over 2m\n- canary: 4798 requests, error ratio 9.96%%, p95 5ms\nDecision: rollback\n' >"$work/report"

notify() {
  env -i PATH="$PATH" IMAGE=coffee-standin:2.0.0-fail0.2 TARGET=production \
    RUN_URL=https://github.com/example/runs/1 "$@" "$script"
}

# message <name> <python assertions on `e`, the embed> <VAR=value>...
message() {
  local name=$1 check=$2
  shift 2
  if notify NOTIFY_DRY_RUN=1 "$@" >"$work/payload" 2>"$work/err" &&
    python3 -c "import json, sys
p = json.load(open(sys.argv[1]))
e = p['embeds'][0]
fields = {f['name']: f['value'] for f in e['fields']}
$check" "$work/payload"; then
    ok "$name"
  else
    fail_case "$name" "$(cat "$work/payload" "$work/err")"
  fi
}

message "a promotion is green and names the VM, image, and run" \
  "assert e['title'] == 'Canary promoted on production', e
assert e['color'] == 0x2ECC71 and e['url'] == 'https://github.com/example/runs/1', e
assert fields == {'VM': 'production', 'Image': 'coffee-standin:2.0.0-fail0.2', 'Decision': 'promote'}, fields" \
  OUTCOME=promoted DECISION=promote REPORT_FILE="$work/report"
message "a rollback is red and carries the gate's report" \
  "assert e['title'] == 'Canary rolled back on production' and e['color'] == 0xE74C3C, e
assert '9.96%' in e['description'] and fields['Decision'] == 'rollback', e" \
  OUTCOME=rolled-back DECISION=rollback REPORT_FILE="$work/report"
message "a release the gate never judged says an earlier step failed" \
  "assert 'did not decide because an earlier step failed' in e['description'], e
assert fields['Decision'] == 'none', fields" \
  OUTCOME=rolled-back DECISION=
message "a missing report still posts" \
  "assert 'No gate report was recorded' in e['description'], e" \
  OUTCOME=rolled-back DECISION=undecided REPORT_FILE="$work/absent"
printf 'FAIL GET /coffees: answered 500, want 200\nok   POST /orders answered 201\n' >"$work/smoke"
message "a failed staging release is red, names staging, and carries the smoke report" \
  "assert e['title'] == 'Release failed on staging' and e['color'] == 0xE74C3C, e
assert 'FAIL GET /coffees' in e['description'] and 'canary gate' not in e['description'], e
assert fields['VM'] == 'staging' and fields['Decision'] == 'none', fields" \
  OUTCOME=staging-failed DECISION= TARGET=staging REPORT_FILE="$work/smoke"
message "a failed staging release without a report says the release stopped" \
  "assert 'staging checks failed' in e['description'] and 'canary gate' not in e['description'], e" \
  OUTCOME=staging-failed DECISION= TARGET=staging REPORT_FILE="$work/absent"
python3 -c "print('x' * 9000)" >"$work/long"
message "a long report fits Discord's description limit" \
  "assert len(e['description']) <= 4096, len(e['description'])" \
  OUTCOME=rolled-back DECISION=rollback REPORT_FILE="$work/long"

if notify NOTIFY_DRY_RUN=1 OUTCOME=maybe >/dev/null 2>"$work/err"; then
  fail_case "an unknown outcome is refused" "exit 0"
elif grep -q "promoted, rolled-back, or staging-failed" "$work/err"; then
  ok "an unknown outcome is refused with the choices"
else
  fail_case "an unknown outcome is refused" "$(cat "$work/err")"
fi

if notify OUTCOME=promoted DECISION=promote >"$work/out" 2>&1 && grep -q "DISCORD_WEBHOOK_URL is not set" "$work/out"; then
  ok "no webhook skips the post with a notice"
else
  fail_case "no webhook skips the post with a notice" "$(cat "$work/out")"
fi

# fake <status>: serve one POST, recording its path and body, answering with <status>.
fake() {
  port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
  python3 - "$port" "$1" "$work/request" >/dev/null 2>&1 <<'EOF' &
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
port, status, out = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
posted = []
class H(BaseHTTPRequestHandler):
    def do_POST(self):
        posted.append(True)
        body = self.rfile.read(int(self.headers["Content-Length"])).decode()
        json.dump({"path": self.path, "body": body}, open(out, "w"))
        reply = json.dumps({"id": "1234567890"} if status == 200 else {"message": "Invalid Form Body"}).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(reply)))
        self.end_headers()
        self.wfile.write(reply)
    def log_message(self, *a):
        pass
# Serve until the POST arrives; the readiness probe's empty connection must not end the server.
server = HTTPServer(("127.0.0.1", port), H)
while not posted:
    server.handle_request()
EOF
  server=$!
  for _ in $(seq 1 20); do
    python3 -c "import socket, sys; socket.create_connection(('127.0.0.1', int(sys.argv[1])), 0.2)" "$port" 2>/dev/null && break
    sleep 0.1
  done
}

secret_path="/api/webhooks/42/not-a-real-token"
fake 200
if notify OUTCOME=promoted DECISION=promote DISCORD_WEBHOOK_URL="http://127.0.0.1:$port$secret_path" \
  >"$work/out" 2>&1 && grep -q "message 1234567890" "$work/out" &&
  python3 -c "import json, sys
r = json.load(open(sys.argv[1]))
assert r['path'].endswith('?wait=true'), r['path']
assert json.loads(r['body'])['embeds'][0]['title'] == 'Canary promoted on production'" "$work/request"; then
  ok "a post waits for Discord and reports the message id"
else
  fail_case "a post waits for Discord and reports the message id" "$(cat "$work/out")"
fi
wait "$server" 2>/dev/null

rm -f "$work/request"
fake 400
if notify OUTCOME=rolled-back DECISION=rollback DISCORD_WEBHOOK_URL="http://127.0.0.1:$port$secret_path" \
  >"$work/out" 2>&1; then
  fail_case "a refused post fails" "exit 0"
elif [[ ! -s $work/request ]]; then
  fail_case "a refused post fails" "the post never reached the server"
elif ! grep -q "Discord refused the release message" "$work/out"; then
  fail_case "a refused post fails" "$(cat "$work/out")"
elif grep -q "not-a-real-token" "$work/out"; then
  fail_case "a refused post keeps the webhook URL out of the output" "$(cat "$work/out")"
else
  ok "a refused post fails without printing the webhook URL"
fi
wait "$server" 2>/dev/null

if [[ $failures -ne 0 ]]; then
  echo "$failures failing case(s)"
  exit 1
fi
echo "all cases pass"
