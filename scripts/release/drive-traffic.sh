#!/usr/bin/env bash
# Drives GET /coffees and POST /orders through nginx with k6: drive-traffic.sh [--thresholds] TIME.
# For a canary it runs the analysis window plus 30 seconds without thresholds, since the gate
# judges the canary; with --thresholds it runs TIME and fails on errors or slow answers.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
k6_image="grafana/k6:2.2.0"
thresholds=off
if [[ ${1:-} == --thresholds ]]; then
  thresholds=on
  shift
fi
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
[[ $thresholds == on ]] || seconds=$((seconds + ${TRAFFIC_MARGIN_SECONDS:-30}))
if [[ -n ${TRAFFIC_DRY_RUN:-} ]]; then
  echo "would run k6 against $url for $seconds seconds with $clients users, thresholds $thresholds"
  exit 0
fi

args=(run --quiet)
[[ $thresholds == on ]] || args+=(--no-thresholds)
docker run --rm --network "${TRAFFIC_NETWORK:-host}" \
  -v "$root/scripts/release/traffic.js:/traffic.js:ro" \
  -e "BASE_URL=$url" -e "DURATION=${seconds}s" -e "VUS=$clients" \
  "$k6_image" "${args[@]}" /traffic.js
