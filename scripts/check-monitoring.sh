#!/usr/bin/env bash
# Validates the monitoring config and runs the rule unit tests inside the pinned images.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
prometheus_image="prom/prometheus:v3.15.1"
alertmanager_image="prom/alertmanager:v0.34.1"

in_prometheus() {
  docker run --rm --entrypoint sh -v "$root/monitoring:/monitoring:ro" \
    -w /monitoring/prometheus "$prometheus_image" -c "$1"
}

amtool() {
  docker run --rm --entrypoint amtool -v "$root/monitoring:/monitoring:ro" \
    "$alertmanager_image" "$@"
}

in_prometheus "promtool check config prometheus.yml"
in_prometheus "promtool test rules tests/*.test.yml"

config=/monitoring/alertmanager/alertmanager.yml
amtool check-config "$config"
receiver="$(amtool config routes test --config.file="$config" \
  alertname=AppHighErrorRatio severity=critical track=canary)"
if [[ $receiver != discord ]]; then
  echo "Critical canary alerts route to '$receiver', want 'discord'. Fix the route in monitoring/alertmanager/alertmanager.yml." >&2
  exit 1
fi
echo "Critical canary alerts route to discord."
