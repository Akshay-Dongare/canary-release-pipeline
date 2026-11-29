#!/usr/bin/env bash
# Drives ansible/canary.yml against stand-in containers: deploy, a 10% canary, promotion, rollback.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
project="canary-test-$$"
port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
failures=0

cleanup() {
  docker compose -p "$project" --project-directory "$work" -f "$work/compose.yml" --profile canary \
    down --remove-orphans >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

fail_case() {
  echo "FAIL $1: $2"
  failures=$((failures + 1))
}

ok() { echo "ok   $1"; }

# expect_eq <name> <got> <want>
expect_eq() {
  if [[ $2 == "$3" ]]; then
    ok "$1"
  else
    fail_case "$1" "got: $2"
  fi
}

# play <canary_action> [extra -e args...]
play() {
  ansible-playbook -i localhost, -c local "$root/ansible/canary.yml" \
    -e "deploy_dir=$work compose_project=$project http_port=$port" \
    -e "ansible_python_interpreter=$(command -v python3)" \
    -e "canary_action=$1" "${@:2}" >"$work/play.log" 2>&1
}

# serve <n>: send n requests and print "<served-by> <version>" for each.
serve() {
  local i
  for ((i = 0; i < $1; i++)); do
    curl -s -o /dev/null -w '%header{x-served-by} %header{x-version} %{http_code}\n' \
      "http://127.0.0.1:$port/coffees"
  done
}

# load <file>: four clients alternate GET /coffees and POST /order until $work/stop exists,
# appending each status code to <file>. Slow, mixed traffic keeps requests in flight
# while containers stop, and nginx never retries a POST that reached a backend.
load() {
  rm -f "$work/stop"
  local _
  for _ in 1 2 3 4; do
    (
      while [[ ! -e $work/stop ]]; do
        curl -s -o /dev/null -w '%{http_code}\n' "http://127.0.0.1:$port/coffees"
        curl -s -o /dev/null -w '%{http_code}\n' -X POST -H 'Content-Type: application/json' \
          -d '{"coffeeId": 1, "quantity": 1}' "http://127.0.0.1:$port/order"
      done >>"$1"
    ) &
  done
}

# unload <file>: stop the clients and print "<failed> failed of <total>".
unload() {
  touch "$work/stop"
  wait
  awk '$1 != 200 && $1 != 201 { bad++ } END { printf "%d failed of %d\n", bad, NR }' "$1"
}

# The rolled-back canary is slow, so requests are still in flight when it is removed.
for build in 1.0.0:0.2 2.0.0:0.2 3.0.0:2; do
  docker build -q -t "coffee-standin:${build%%:*}" --build-arg "STANDIN_VERSION=${build%%:*}" \
    --build-arg "LATENCY_SECONDS=${build##*:}" "$root/tests/standin" >/dev/null
done
mkdir -p "$work/nginx/conf.d"
cp "$root/deploy/compose.yml" "$work/compose.yml"
cp "$root/deploy/nginx/nginx.conf" "$work/nginx/nginx.conf"

if play deploy -e image=coffee-standin:1.0.0; then
  got="$(serve 20 | sort | uniq -c | awk '{$1=$1}; 1')"
  expect_eq "deploy serves stable only" "$got" "20 app-stable 1.0.0 200"
else
  fail_case "deploy" "playbook failed: $(tail -5 "$work/play.log")"
fi

if play start -e image=coffee-standin:2.0.0 -e canary_weight=10; then
  got="$(serve 100 | sort | uniq -c | awk '{$1=$1}; 1' | tr '\n' ';')"
  expect_eq "start sends exactly 10% to the canary" "$got" "10 app-canary 2.0.0 200;90 app-stable 1.0.0 200;"
else
  fail_case "start" "playbook failed: $(tail -5 "$work/play.log")"
fi

load "$work/during-promote"
if play promote; then
  result="$(unload "$work/during-promote")"
  expect_eq "promotion drops no requests" "${result%% *}" "0"
  echo "     ($result)"
  got="$(serve 20 | sort | uniq -c | awk '{$1=$1}; 1')"
  expect_eq "promote moves all traffic to the new version" "$got" "20 app-stable 2.0.0 200"
else
  unload "$work/during-promote" >/dev/null
  fail_case "promote" "playbook failed: $(tail -5 "$work/play.log")"
fi

if play start -e image=coffee-standin:3.0.0 -e canary_weight=10; then
  load "$work/during-rollback"
  rolled_back=0
  play rollback && rolled_back=1
  result="$(unload "$work/during-rollback")"
  expect_eq "rollback drops no requests" "${result%% *}" "0"
  echo "     ($result)"
fi
if [[ ${rolled_back:-0} == 1 ]]; then
  got="$(serve 20 | sort | uniq -c | awk '{$1=$1}; 1')"
  expect_eq "rollback returns all traffic to stable" "$got" "20 app-stable 2.0.0 200"
  running="$(docker compose -p "$project" --project-directory "$work" -f "$work/compose.yml" \
    --profile canary ps -q app-canary)"
  expect_eq "rollback removes the canary container" "${running:-none}" "none"
else
  fail_case "rollback" "playbook failed: $(tail -5 "$work/play.log")"
fi

if play start -e image=coffee-standin:3.0.0 -e canary_weight=150; then
  fail_case "out-of-range weight is refused" "playbook succeeded"
elif grep -q "canary_weight" "$work/play.log"; then
  ok "out-of-range weight is refused with the reason"
else
  fail_case "out-of-range weight is refused" "no mention of canary_weight: $(tail -5 "$work/play.log")"
fi

if play promote-everything; then
  fail_case "unknown action is refused" "playbook succeeded"
elif grep -q "canary_action" "$work/play.log"; then
  ok "unknown action is refused with the reason"
else
  fail_case "unknown action is refused" "no mention of canary_action: $(tail -5 "$work/play.log")"
fi

if [[ $failures -ne 0 ]]; then
  echo "$failures failing case(s)"
  exit 1
fi
echo "all cases pass"
