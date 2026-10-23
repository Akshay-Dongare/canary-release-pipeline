#!/usr/bin/env bash
# Sends GET /coffees and POST /orders through nginx for the analysis window plus 30 seconds.
set -euo pipefail

window=${1:-}
url=${TRAFFIC_URL:-http://127.0.0.1:${HTTP_PORT:-80}}
clients=${TRAFFIC_CLIENTS:-4}

if [[ ! $window =~ ^([1-9][0-9]*)([smh])$ ]]; then
  echo "::error::window '$window' is not a Prometheus duration such as 5m." >&2
  exit 1
fi
case ${BASH_REMATCH[2]} in
  s) seconds=${BASH_REMATCH[1]} ;;
  m) seconds=$((BASH_REMATCH[1] * 60)) ;;
  h) seconds=$((BASH_REMATCH[1] * 3600)) ;;
esac
# The extra 30 seconds keep the gate's window clear of whatever ran before this canary.
seconds=$((seconds + 30))
if [[ -n ${TRAFFIC_DRY_RUN:-} ]]; then
  echo "would send traffic to $url for $seconds seconds"
  exit 0
fi

codes="$(mktemp)"
trap 'rm -f "$codes"' EXIT
end=$((SECONDS + seconds))
for ((c = 0; c < clients; c++)); do
  while ((SECONDS < end)); do
    curl -s -o /dev/null -w '%{http_code}\n' "$url/coffees"
    curl -s -o /dev/null -w '%{http_code}\n' -X POST "$url/orders"
  done >>"$codes" &
done
wait
sort "$codes" | uniq -c | awk -v s="$seconds" 'BEGIN { printf "Sent traffic for %d seconds:", s } { printf " %s x%d", $2, $1 } END { print "" }'
