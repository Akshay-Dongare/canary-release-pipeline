#!/usr/bin/env bash
# Picks the release image: INPUT_IMAGE when set, otherwise the stand-in app built for this run.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"

fail() {
  echo "::error::$1" >&2
  exit 1
}

[[ -n ${GITHUB_OUTPUT:-} ]] ||
  fail "GITHUB_OUTPUT is not set. Run inside GitHub Actions, or point GITHUB_OUTPUT at a file to run locally."

if [[ -n ${INPUT_IMAGE:-} ]]; then
  echo "image=$INPUT_IMAGE" >>"$GITHUB_OUTPUT"
  echo "Releasing $INPUT_IMAGE."
  exit 0
fi

version=${STANDIN_VERSION:-}
ratio=${STANDIN_FAIL_RATIO:-0}
latency=${STANDIN_LATENCY:-0}
[[ $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] ||
  fail "standin_version '$version' is not MAJOR.MINOR.PATCH, such as 1.0.0."
[[ $ratio =~ ^(0(\.[0-9]+)?|1(\.0+)?)$ ]] ||
  fail "standin_fail_ratio '$ratio' is not a number from 0 to 1, such as 0.2."
[[ $latency =~ ^[0-9](\.[0-9]+)?$ ]] ||
  fail "standin_latency '$latency' is not a number of seconds below 10, such as 0.1."

image="coffee-standin:$version-fail$ratio-latency$latency"
docker build -q -t "$image" --build-arg "STANDIN_VERSION=$version" \
  --build-arg "FAIL_RATIO=$ratio" --build-arg "LATENCY_SECONDS=$latency" \
  "$root/tests/standin" >/dev/null
echo "image=$image" >>"$GITHUB_OUTPUT"
echo "Releasing the stand-in app $version, failing $ratio of GET /coffees, ${latency}s slower per response."
