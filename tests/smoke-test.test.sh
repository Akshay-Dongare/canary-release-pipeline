#!/usr/bin/env bash
# Tests for scripts/release/smoke-test.sh, against a fake app.
set -u

root="$(cd "$(dirname "$0")/.." && pwd)"
script="$root/scripts/release/smoke-test.sh"
work="$(mktemp -d)"
failures=0

fail_case() {
  echo "FAIL $1: $2"
  failures=$((failures + 1))
}

ok() { echo "ok   $1"; }

# The fake app answers each "METHOD /path" from routes.json and records every request.
port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
echo '{}' >"$work/routes.json"
python3 - "$port" "$work" >/dev/null 2>&1 <<'EOF' &
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
port, work = int(sys.argv[1]), sys.argv[2]
class H(BaseHTTPRequestHandler):
    def answer(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length).decode() if length else ""
        with open(f"{work}/requests.jsonl", "a") as f:
            f.write(json.dumps({"method": self.command, "path": self.path, "body": body,
                                "type": self.headers.get("Content-Type", "")}) + "\n")
        route = json.load(open(f"{work}/routes.json")).get(f"{self.command} {self.path}",
                                                           {"status": 404, "body": "not found"})
        reply = route["body"].encode()
        self.send_response(route["status"])
        self.send_header("Content-Length", str(len(reply)))
        self.end_headers()
        self.wfile.write(reply)
    do_GET = do_POST = answer
    def log_message(self, *a):
        pass
HTTPServer(("127.0.0.1", port), H).serve_forever()
EOF
server=$!
trap '{ kill "$server" && wait "$server"; } 2>/dev/null; rm -rf "$work"' EXIT
for _ in $(seq 1 20); do
  python3 -c "import socket, sys; socket.create_connection(('127.0.0.1', int(sys.argv[1])), 0.2)" "$port" 2>/dev/null && break
  sleep 0.1
done

# routes <json>: the fake app's answers for the next case, which starts with no requests.
routes() {
  printf '%s' "$1" >"$work/routes.tmp" && mv "$work/routes.tmp" "$work/routes.json"
  : >"$work/requests.jsonl"
}

smoke() {
  env -i PATH="$PATH" SMOKE_ATTEMPTS=2 SMOKE_RETRY_SECONDS=0 "$script" "http://127.0.0.1:$port" >"$work/out" 2>&1
}

coffees='"GET /coffees": {"status": 200, "body": "[{\"name\": \"Latte\", \"price\": 5}]"}'
ordered='"POST /order": {"status": 201, "body": "{\"status\": \"ordered\"}"}'

routes "{$coffees, $ordered}"
if smoke && [[ $(grep -c '^ok ' "$work/out") -eq 2 ]] && python3 -c "import json, sys
r = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
post = [q for q in r if q['method'] == 'POST'][0]
assert post['path'] == '/order' and post['type'] == 'application/json', post
assert json.loads(post['body']) == {'coffeeId': 1, 'quantity': 1}, post" "$work/requests.jsonl"; then
  ok "a healthy app passes both checks, ordering a coffee by its ID"
else
  fail_case "a healthy app passes both checks" "$(cat "$work/out")"
fi

routes "{\"GET /coffees\": {\"status\": 500, \"body\": \"boom\"}, $ordered}"
if smoke; then
  fail_case "a failing coffee list fails" "exit 0"
elif grep -q '^FAIL GET /coffees' "$work/out" && grep -q '500' "$work/out" && grep -q '^ok   POST /order' "$work/out"; then
  ok "a failing coffee list fails, and the order check still runs"
else
  fail_case "a failing coffee list fails" "$(cat "$work/out")"
fi

routes "{\"GET /coffees\": {\"status\": 200, \"body\": \"<html>maintenance</html>\"}, $ordered}"
if smoke; then
  fail_case "a coffee list that is not JSON fails" "exit 0"
elif grep -q '^FAIL GET /coffees' "$work/out" && grep -q 'JSON list' "$work/out"; then
  ok "a coffee list that is not a JSON list fails"
else
  fail_case "a coffee list that is not JSON fails" "$(cat "$work/out")"
fi

routes "{$coffees, \"POST /order\": {\"status\": 400, \"body\": \"bad order\"}}"
if smoke; then
  fail_case "a refused order fails" "exit 0"
elif grep -q '^FAIL POST /order' "$work/out" && grep -q '400' "$work/out"; then
  ok "a refused order fails"
else
  fail_case "a refused order fails" "$(cat "$work/out")"
fi

routes "{$coffees, $ordered}"
if smoke && [[ $(grep -c '"GET"' "$work/requests.jsonl") -eq 1 ]]; then
  ok "a check that passes is not retried"
else
  fail_case "a check that passes is not retried" "$(cat "$work/out" "$work/requests.jsonl")"
fi

routes "{\"GET /coffees\": {\"status\": 503, \"body\": \"starting\"}, $ordered}"
smoke
if [[ $(grep -c '"GET"' "$work/requests.jsonl") -eq 2 ]]; then
  ok "a failing check is retried SMOKE_ATTEMPTS times"
else
  fail_case "a failing check is retried SMOKE_ATTEMPTS times" "$(cat "$work/requests.jsonl")"
fi

if env -i PATH="$PATH" SMOKE_ATTEMPTS=1 SMOKE_RETRY_SECONDS=0 "$script" http://127.0.0.1:9 >"$work/out" 2>&1; then
  fail_case "an unreachable app fails" "exit 0"
elif [[ $(grep -c '^FAIL ' "$work/out") -eq 2 ]]; then
  ok "an unreachable app fails both checks"
else
  fail_case "an unreachable app fails" "$(cat "$work/out")"
fi

if [[ $failures -ne 0 ]]; then
  echo "$failures failing case(s)"
  exit 1
fi
echo "all cases pass"
