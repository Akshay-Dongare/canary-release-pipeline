#!/usr/bin/env bash
# Picks the release image: INPUT_IMAGE when set, otherwise one built for this run from app/, or
# from tests/standin when IMAGE_SOURCE=standin, tagged with RELEASE_VERSION.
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

version=${RELEASE_VERSION:-}
source=${IMAGE_SOURCE:-app}
ratio=${STANDIN_FAIL_RATIO:-0}
latency=${STANDIN_LATENCY:-0}
[[ $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] ||
  fail "release version '$version' is not MAJOR.MINOR.PATCH, such as 1.0.0."
[[ $ratio =~ ^(0(\.[0-9]+)?|1(\.0+)?)$ ]] ||
  fail "standin_fail_ratio '$ratio' is not a number from 0 to 1, such as 0.2."
[[ $latency =~ ^[0-9](\.[0-9]+)?$ ]] ||
  fail "standin_latency '$latency' is not a number of seconds below 10, such as 0.1."

case $source in
  app)
    # The workflows pass the stand-in's defaults through, so only a fault that would change
    # something is refused; a faulty app release is a change on its release branch instead.
    [[ $ratio =~ ^0(\.0+)?$ && $latency =~ ^0(\.0+)?$ ]] ||
      fail "standin_fail_ratio and standin_latency change only the stand-in; set the image source to standin, or put the fault in the app's release branch."
    image="coffee-app:$version"
    docker build -q -t "$image" --label "org.opencontainers.image.version=$version" "$root/app" >/dev/null
    echo "image=$image" >>"$GITHUB_OUTPUT"
    echo "Releasing the app $version, built from app/."
    ;;
  standin)
    image="coffee-standin:$version-fail$ratio-latency$latency"
    docker build -q -t "$image" --build-arg "STANDIN_VERSION=$version" \
      --build-arg "FAIL_RATIO=$ratio" --build-arg "LATENCY_SECONDS=$latency" \
      "$root/tests/standin" >/dev/null
    echo "image=$image" >>"$GITHUB_OUTPUT"
    echo "Releasing the stand-in app $version, failing $ratio of GET /coffees, ${latency}s slower per response."
    ;;
  *)
    fail "image source '$source' is not app or standin."
    ;;
esac
