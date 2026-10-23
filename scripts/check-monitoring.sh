#!/usr/bin/env bash
# Validates the monitoring config and runs the rule unit tests inside the pinned images.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
prometheus_image="prom/prometheus:v3.15.1"

in_prometheus() {
  docker run --rm --entrypoint sh -v "$root/monitoring:/monitoring:ro" \
    -w /monitoring/prometheus "$prometheus_image" -c "$1"
}

in_prometheus "promtool check config prometheus.yml"
in_prometheus "promtool test rules tests/*.test.yml"
