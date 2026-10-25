#!/usr/bin/env bash
# Runs scripts/release/drive-traffic.sh's real k6 against stand-in containers: thresholds pass a
# healthy release and fail one that errors, and a canary window never fails on errors.
set -u

root="$(cd "$(dirname "$0")/.." && pwd)"
script="$root/scripts/release/drive-traffic.sh"
net="traffic-test-$$"
failures=0

fail_case() {
  echo "FAIL $1: $2"
  failures=$((failures + 1))
}

ok() { echo "ok   $1"; }

cleanup() {
  docker rm -f "$net-healthy" "$net-failing" >/dev/null 2>&1
  docker network rm "$net" >/dev/null 2>&1
}
trap cleanup EXIT

docker network create "$net" >/dev/null
docker build -q -t traffic-test-standin:healthy "$root/tests/standin" >/dev/null
docker build -q -t traffic-test-standin:failing --build-arg FAIL_RATIO=0.5 "$root/tests/standin" >/dev/null
docker run -d --rm --name "$net-healthy" --network "$net" traffic-test-standin:healthy >/dev/null
docker run -d --rm --name "$net-failing" --network "$net" traffic-test-standin:failing >/dev/null

# Requests sent before an app listens are refused and count as failures, so wait for both to
# answer the probe their health check uses; Docker's own check only runs every 5 seconds.
for name in healthy failing; do
  for i in $(seq 1 50); do
    docker exec "$net-$name" python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:3000/health', timeout=1)" \
      >/dev/null 2>&1 && break
    if [[ $i -eq 50 ]]; then
      echo "FAIL the $name stand-in never answered /health"
      exit 1
    fi
    sleep 0.2
  done
done

drive() {
  local name=$1
  shift
  env -i PATH="$PATH" TRAFFIC_NETWORK="$net" TRAFFIC_URL="http://$net-$name:3000" \
    TRAFFIC_MARGIN_SECONDS=0 TRAFFIC_CLIENTS=2 "$script" "$@" >"$out" 2>&1
}
out="$(mktemp)"

if drive healthy --thresholds 5s && grep -q 'http_reqs' "$out"; then
  ok "a healthy release passes the thresholds"
else
  fail_case "a healthy release passes the thresholds" "$(tail -20 "$out")"
fi

if drive failing --thresholds 5s; then
  fail_case "an erroring release fails the thresholds" "exit 0: $(tail -20 "$out")"
elif grep -q 'http_req_failed' "$out"; then
  ok "an erroring release fails the thresholds"
else
  fail_case "an erroring release fails the thresholds" "$(tail -20 "$out")"
fi

if drive failing 5s && grep -q 'http_reqs' "$out"; then
  ok "a canary window keeps sending traffic through errors"
else
  fail_case "a canary window keeps sending traffic through errors" "$(tail -20 "$out")"
fi
rm -f "$out"

if [[ $failures -ne 0 ]]; then
  echo "$failures failing case(s)"
  exit 1
fi
echo "all cases pass"
