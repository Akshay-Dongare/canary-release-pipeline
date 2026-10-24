#!/usr/bin/env bash
# Validates the monitoring config and runs the rule unit tests inside the images the VMs run.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"

# deploy/compose.yml is the one pin, so a Dependabot bump moves the deploy and these checks together.
compose_image() {
  local image
  image="$(awk -v repo="$1" '$1 == "image:" && index($2, repo ":") == 1 { print $2 }' "$root/deploy/compose.yml")"
  [[ $image == "$1":* && $image != *$'\n'* ]] || {
    echo "::error::deploy/compose.yml must pin exactly one $1 image." >&2
    exit 1
  }
  echo "$image"
}
prometheus_image="$(compose_image prom/prometheus)"
alertmanager_image="$(compose_image prom/alertmanager)"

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

# A dashboard query naming a series nobody records shows "No data" instead of failing.
python3 - "$root/monitoring" <<'EOF'
import json, pathlib, re, sys

root = pathlib.Path(sys.argv[1])
recorded = set(re.findall(r"^\s*- record: (\S+)", (root / "prometheus/rules/recording.yml").read_text(), re.M))
problems = []
for path in sorted((root / "grafana/dashboards").glob("*.json")):
    for panel in json.loads(path.read_text())["panels"]:
        for target in panel.get("targets", []):
            if target.get("datasource", {}).get("uid") != "prometheus":
                problems.append(f"{path.name}: panel '{panel['title']}' does not use the provisioned Prometheus data source")
            for name in re.findall(r"track:[A-Za-z0-9_:]+", target.get("expr", "")):
                if name not in recorded:
                    problems.append(f"{path.name}: panel '{panel['title']}' queries {name}, which recording.yml does not record")
if problems:
    sys.exit("\n".join(problems))
print(f"Dashboards query only recorded series ({len(recorded)} recording rules).")
EOF
