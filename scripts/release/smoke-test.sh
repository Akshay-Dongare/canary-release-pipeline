#!/usr/bin/env bash
# Smoke-tests a deployed release through nginx: smoke-test.sh [BASE_URL]. Prints one ok or FAIL
# line per check and fails if any check fails. The routes are the stand-in's until the app lands.
set -uo pipefail

base=${1:-http://127.0.0.1}
attempts=${SMOKE_ATTEMPTS:-5}
retry_seconds=${SMOKE_RETRY_SECONDS:-2}
body="$(mktemp)"
trap 'rm -f "$body"' EXIT
failed=0

# request METHOD PATH [JSON]: prints the HTTP status, 000 when nothing answered; the body goes to $body.
request() {
  local args=(-sS -o "$body" -w '%{http_code}' --max-time 5 -X "$1")
  [[ $# -lt 3 ]] || args+=(-H 'Content-Type: application/json' -d "$3")
  curl "${args[@]}" "$base$2" 2>/dev/null || true
}

is_json_list() {
  python3 -c 'import json, sys; sys.exit(0 if isinstance(json.load(open(sys.argv[1])), list) else 1)' "$body" 2>/dev/null
}

# check NAME WANT_STATUS WANT_LIST METHOD PATH [JSON]: retries a failing check, since the release
# may still be warming up, and reports the last attempt.
check() {
  local name=$1 want=$2 want_list=$3 status reason
  shift 3
  for ((i = 1; i <= attempts; i++)); do
    status="$(request "$@")"
    if [[ $status != "$want" ]]; then
      reason="answered $status, want $want"
    elif [[ $want_list == list ]] && ! is_json_list; then
      reason="answered $status but not with a JSON list"
    else
      echo "ok   $name answered $status"
      return
    fi
    ((i < attempts)) && sleep "$retry_seconds"
  done
  echo "FAIL $name: $reason"
  failed=1
}

check "GET /coffees" 200 list GET /coffees
check "POST /orders" 201 any POST /orders '{"coffee": "Latte", "quantity": 1}'
exit "$failed"
