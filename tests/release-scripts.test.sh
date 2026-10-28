#!/usr/bin/env bash
# Tests for scripts/release/choose-image.sh and scripts/release/drive-traffic.sh.
set -u

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

# A docker stub that records its arguments instead of building anything.
mkdir -p "$work/bin"
printf '#!/usr/bin/env bash\necho "$*" >>"%s/docker.log"\n' "$work" >"$work/bin/docker"
chmod +x "$work/bin/docker"

fail_case() {
  echo "FAIL $1: $2"
  failures=$((failures + 1))
}

# check <name> <want-exit> <want-text> <command...>: <want-text> must appear in the step
# outputs, the docker log, stdout, or stderr.
check() {
  local name=$1 want_exit=$2 want=$3
  shift 3
  : >"$work/outputs"
  : >"$work/docker.log"
  "$@" >"$work/stdout" 2>"$work/stderr"
  local got=$?
  if [[ $got -ne $want_exit ]]; then
    fail_case "$name" "exit $got, want $want_exit ($(cat "$work/stderr"))"
  elif ! grep -qF -- "$want" "$work/outputs" "$work/docker.log" "$work/stdout" "$work/stderr"; then
    fail_case "$name" "missing '$want'"
  else
    echo "ok   $name"
  fi
}

choose() {
  env -i PATH="$work/bin:$PATH" GITHUB_OUTPUT="$work/outputs" "$@" "$root/scripts/release/choose-image.sh"
}

traffic() {
  env -i PATH="$PATH" TRAFFIC_DRY_RUN=1 "$root/scripts/release/drive-traffic.sh" "$@"
}

check "a given image is used as is" 0 "image=ghcr.io/example/coffee:1.4.0" \
  choose INPUT_IMAGE=ghcr.io/example/coffee:1.4.0
if [[ -s $work/docker.log ]]; then
  fail_case "a given image builds nothing" "docker was called: $(cat "$work/docker.log")"
else
  echo "ok   a given image builds nothing"
fi
check "the app is built by default, tagged with the release version" 0 "image=coffee-app:2.0.0" \
  choose RELEASE_VERSION=2.0.0
check "the app is built from app/" 0 "$root/app" \
  choose RELEASE_VERSION=2.0.0
check "the app image is labelled with its version" 0 "org.opencontainers.image.version=2.0.0" \
  choose RELEASE_VERSION=2.0.0
check "IMAGE_SOURCE=app builds the app" 0 "image=coffee-app:1.4.0" \
  choose RELEASE_VERSION=1.4.0 IMAGE_SOURCE=app
check "a zero ratio and latency are accepted with the app" 0 "image=coffee-app:1.0.0" \
  choose RELEASE_VERSION=1.0.0 STANDIN_FAIL_RATIO=0 STANDIN_LATENCY=0
check "a failure ratio with the app is refused" 1 "only the stand-in" \
  choose RELEASE_VERSION=1.0.0 STANDIN_FAIL_RATIO=0.2
check "a latency with the app is refused" 1 "only the stand-in" \
  choose RELEASE_VERSION=1.0.0 STANDIN_LATENCY=0.1
check "an unknown image source is refused" 1 "app or standin" \
  choose RELEASE_VERSION=1.0.0 IMAGE_SOURCE=prod
check "a missing version is refused" 1 "MAJOR.MINOR.PATCH" \
  choose IMAGE_SOURCE=app
check "the stand-in is built with its version and failure ratio" 0 \
  "--build-arg STANDIN_VERSION=2.0.0 --build-arg FAIL_RATIO=0.2" \
  choose IMAGE_SOURCE=standin RELEASE_VERSION=2.0.0 STANDIN_FAIL_RATIO=0.2
check "the stand-in image is named after all three" 0 "image=coffee-standin:2.0.0-fail0.2-latency0" \
  choose IMAGE_SOURCE=standin RELEASE_VERSION=2.0.0 STANDIN_FAIL_RATIO=0.2
check "the failure ratio defaults to 0" 0 "image=coffee-standin:1.0.0-fail0-latency0" \
  choose IMAGE_SOURCE=standin RELEASE_VERSION=1.0.0
check "the stand-in is built with its latency" 0 "--build-arg LATENCY_SECONDS=0.3" \
  choose IMAGE_SOURCE=standin RELEASE_VERSION=2.0.0 STANDIN_LATENCY=0.3
check "a slow stand-in's image names its latency" 0 "image=coffee-standin:2.0.0-fail0-latency0.3" \
  choose IMAGE_SOURCE=standin RELEASE_VERSION=2.0.0 STANDIN_LATENCY=0.3
check "the latency defaults to 0" 0 "--build-arg LATENCY_SECONDS=0" \
  choose IMAGE_SOURCE=standin RELEASE_VERSION=1.0.0
check "a negative latency is refused" 1 "seconds below 10" \
  choose IMAGE_SOURCE=standin RELEASE_VERSION=1.0.0 STANDIN_LATENCY=-1
check "a non-numeric latency is refused" 1 "seconds below 10" \
  choose IMAGE_SOURCE=standin RELEASE_VERSION=1.0.0 STANDIN_LATENCY=slow
check "a latency of 10 seconds or more is refused" 1 "seconds below 10" \
  choose IMAGE_SOURCE=standin RELEASE_VERSION=1.0.0 STANDIN_LATENCY=10
check "a two-part version is refused" 1 "MAJOR.MINOR.PATCH" \
  choose IMAGE_SOURCE=standin RELEASE_VERSION=1.2
check "a ratio above 1 is refused" 1 "from 0 to 1" \
  choose IMAGE_SOURCE=standin RELEASE_VERSION=1.0.0 STANDIN_FAIL_RATIO=1.5
check "a non-numeric ratio is refused" 1 "from 0 to 1" \
  choose IMAGE_SOURCE=standin RELEASE_VERSION=1.0.0 STANDIN_FAIL_RATIO=half
check "a missing GITHUB_OUTPUT is explained" 1 "GITHUB_OUTPUT is not set" \
  env -i PATH="$PATH" INPUT_IMAGE=x "$root/scripts/release/choose-image.sh"

check "minutes add 30 seconds of margin" 0 "for 330 seconds" traffic 5m
check "seconds add 30 seconds of margin" 0 "for 75 seconds" traffic 45s
check "hours add 30 seconds of margin" 0 "for 3630 seconds" traffic 1h
check "a malformed window is refused" 1 "such as 5m" traffic "5 minutes"
check "a canary window runs k6 without thresholds" 0 "thresholds off" traffic 5m
check "--thresholds keeps the time as given" 0 "for 30 seconds" traffic --thresholds 30s
check "--thresholds turns the thresholds on" 0 "thresholds on" traffic --thresholds 30s
check "--thresholds still needs a duration" 1 "such as 5m" traffic --thresholds
check "a missing window is refused" 1 "such as 5m" traffic

if [[ $failures -ne 0 ]]; then
  echo "$failures failing case(s)"
  exit 1
fi
echo "all cases pass"
