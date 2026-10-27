#!/usr/bin/env bash
# Builds app/'s image and checks it from the outside: stages, user, health check, what it serves,
# and what it leaves out.
set -u

root="$(cd "$(dirname "$0")/.." && pwd)"
image="app-image-test:$$"
name="app-image-test-$$"
failures=0

fail_case() {
  echo "FAIL $1: $2"
  failures=$((failures + 1))
}

ok() { echo "ok   $1"; }

cleanup() {
  docker rm -f "$name" >/dev/null 2>&1
  docker image rm -f "$image" >/dev/null 2>&1
}
trap cleanup EXIT

if ! out="$(docker build -q -t "$image" "$root/app" 2>&1)"; then
  echo "FAIL the image builds from app/: $out"
  exit 1
fi
ok "the image builds from app/"

stages="$(grep -c -i '^FROM ' "$root/app/Dockerfile")"
if [[ $stages -ge 2 ]]; then
  ok "the Dockerfile has $stages stages"
else
  fail_case "the Dockerfile is multi-stage" "$stages FROM line(s)"
fi

user="$(docker image inspect --format '{{.Config.User}}' "$image")"
uid="$(docker run --rm "$image" id -u)"
if [[ -n $user && $uid != 0 ]]; then
  ok "the app runs as $user, uid $uid, not root"
else
  fail_case "the app runs as a non-root user" "user '$user', uid $uid"
fi

# The probe must fail when nothing listens, or a healthy status would prove nothing.
# .Config.Healthcheck reads null when the image has none; asking for its Test field errors instead.
probe="$(docker image inspect --format '{{json .Config.Healthcheck}}' "$image")"
# Read the probe's arguments NUL-separated, which macOS's bash 3.2 can do without mapfile.
cmd=()
while IFS= read -r -d '' arg; do cmd+=("$arg"); done < <(python3 -c '
import json, sys
test = (json.loads(sys.argv[1]) or {}).get("Test") or ["NONE"]
args = ["sh", "-c", test[1]] if test[0] == "CMD-SHELL" else test[1:] if test[0] == "CMD" else []
sys.stdout.write("".join(a + "\0" for a in args))' "$probe")
if [[ ${#cmd[@]} -eq 0 ]]; then
  fail_case "the image has a health check" "none defined: $probe"
else
  if docker run --rm "$image" "${cmd[@]}" >/dev/null 2>&1; then
    fail_case "the health check fails while the app is down" "it passed with nothing listening"
  else
    ok "the health check fails while the app is down"
  fi
fi

docker run -d --name "$name" "$image" >/dev/null
health=""
for _ in $(seq 1 30); do
  health="$(docker inspect --format '{{.State.Health.Status}}' "$name" 2>/dev/null)"
  [[ $health == healthy ]] && break
  sleep 1
done
if [[ $health == healthy ]]; then
  ok "the container reports healthy"
else
  fail_case "the container reports healthy" "status '$health'; $(docker logs "$name" 2>&1 | tail -3)"
fi

coffees="$(docker exec "$name" wget -q -O - http://127.0.0.1:3000/coffees 2>&1)"
if [[ $coffees == *'"name":"Latte"'* ]]; then
  ok "the container serves GET /coffees"
else
  fail_case "the container serves GET /coffees" "$coffees"
fi

# By now the health check has probed several times, and none of those probes may be counted.
counts="$(docker exec "$name" wget -q -O - http://127.0.0.1:3000/metrics 2>&1 | grep '^http_request_duration_seconds_count')"
if [[ $counts == 'http_request_duration_seconds_count{method="GET",route="/coffees",status="200"} 1' ]]; then
  ok "the container counts that request in /metrics, and none of its health checks"
else
  fail_case "the container counts that request in /metrics, and none of its health checks" "$(tr '\n' ' ' <<<"$counts")"
fi

# Only the runtime packages ship; the test and lint tools and the tests themselves stay out.
leftovers="$(docker run --rm "$image" sh -c 'for p in node_modules/jest node_modules/eslint node_modules/supertest test eslint.config.js; do [ -e "$p" ] && echo "$p"; done; true')"
if [[ -z $leftovers ]]; then
  ok "the image leaves out the dev packages, tests, and lint config"
else
  fail_case "the image leaves out the dev packages, tests, and lint config" "$(tr '\n' ' ' <<<"$leftovers")"
fi

if [[ $failures -ne 0 ]]; then
  echo "$failures failing case(s)"
  exit 1
fi
echo "all cases pass"
