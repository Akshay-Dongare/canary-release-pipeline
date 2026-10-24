#!/usr/bin/env bash
# Tests for scripts/resolve-release-version.sh.
set -u

root="$(cd "$(dirname "$0")/.." && pwd)"
script="$root/scripts/resolve-release-version.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

fail_case() {
  echo "FAIL $1: $2"
  failures=$((failures + 1))
}

# expect <name> <exit> <text>... -- <VAR=value>...
# Every <text> must appear in the step outputs, stdout, or stderr.
expect() {
  local name=$1 want_exit=$2
  shift 2
  local wants=()
  while [[ $1 != -- ]]; do
    wants+=("$1")
    shift
  done
  shift
  : >"$work/outputs"
  env -i PATH="$PATH" GITHUB_OUTPUT="$work/outputs" "$@" \
    "$script" >"$work/stdout" 2>"$work/stderr"
  local got_exit=$?
  if [[ $got_exit -ne $want_exit ]]; then
    fail_case "$name" "exit $got_exit, want $want_exit ($(cat "$work/stderr"))"
    return
  fi
  if [[ $want_exit -ne 0 && -s $work/outputs ]]; then
    fail_case "$name" "wrote step outputs on failure"
    return
  fi
  local want
  for want in "${wants[@]}"; do
    if ! grep -qF -- "$want" "$work/outputs" "$work/stdout" "$work/stderr"; then
      fail_case "$name" "missing '$want'"
      return
    fi
  done
  echo "ok   $name"
}

expect "push resolves the branch version" 0 "version=1.2.3" "dry_run=false" -- \
  EVENT_NAME=push REF_NAME=release/1.2.3
expect "push accepts a zero major" 0 "version=0.1.0" -- \
  EVENT_NAME=push REF_NAME=release/0.1.0
expect "push accepts multi-digit parts" 0 "version=10.20.30" -- \
  EVENT_NAME=push REF_NAME=release/10.20.30
expect "dispatch is a dry run" 0 "version=1.2.3" "dry_run=true" -- \
  EVENT_NAME=workflow_dispatch INPUT_VERSION=1.2.3
expect "a push to main releases the merged release branch" 0 "version=0.1.0" "dry_run=false" -- \
  EVENT_NAME=push REF_NAME=main MERGED_REF=release/0.1.0

expect "push rejects two-part versions" 1 "release/MAJOR.MINOR.PATCH" -- \
  EVENT_NAME=push REF_NAME=release/1.2
expect "push rejects a v prefix" 1 "release/MAJOR.MINOR.PATCH" -- \
  EVENT_NAME=push REF_NAME=release/v1.2.3
expect "push rejects leading zeros" 1 "release/MAJOR.MINOR.PATCH" -- \
  EVENT_NAME=push REF_NAME=release/01.2.3
expect "push rejects pre-release suffixes" 1 "release/MAJOR.MINOR.PATCH" -- \
  EVENT_NAME=push REF_NAME=release/1.2.3-rc.1
expect "push rejects nested paths" 1 "release/MAJOR.MINOR.PATCH" -- \
  EVENT_NAME=push REF_NAME=release/1.2.3/extra
expect "push rejects non-release branches" 1 "release/MAJOR.MINOR.PATCH" -- \
  EVENT_NAME=push REF_NAME=dev
expect "push rejects a bare version branch" 1 "release/MAJOR.MINOR.PATCH" -- \
  EVENT_NAME=push REF_NAME=1.2.3
expect "push rejects embedded newlines" 1 "release/MAJOR.MINOR.PATCH" -- \
  EVENT_NAME=push "REF_NAME=release/1.2.3
version=9.9.9"
expect "dispatch rejects an empty version" 1 "MAJOR.MINOR.PATCH" -- \
  EVENT_NAME=workflow_dispatch INPUT_VERSION=
expect "dispatch rejects trailing whitespace" 1 "MAJOR.MINOR.PATCH" -- \
  EVENT_NAME=workflow_dispatch "INPUT_VERSION=1.2.3 "
expect "other events cannot release" 1 "cannot start a release" -- \
  EVENT_NAME=pull_request REF_NAME=release/1.2.3
expect "main refuses a merged feature branch" 1 "main only takes release branches" "feat/12-thing" -- \
  EVENT_NAME=push REF_NAME=main MERGED_REF=feat/12-thing
expect "main refuses a malformed release branch" 1 "main only takes release branches" -- \
  EVENT_NAME=push REF_NAME=main MERGED_REF=release/0.1
expect "main refuses a push that merged nothing" 1 "main only takes release branches" -- \
  EVENT_NAME=push REF_NAME=main MERGED_REF=
expect "a merged ref only counts on main" 1 "release/MAJOR.MINOR.PATCH" -- \
  EVENT_NAME=push REF_NAME=dev MERGED_REF=release/0.1.0

if env -i PATH="$PATH" EVENT_NAME=push REF_NAME=release/1.2.3 "$script" \
  >/dev/null 2>"$work/stderr"; then
  fail_case "missing GITHUB_OUTPUT" "exit 0, want 1"
elif ! grep -qF "GITHUB_OUTPUT is not set" "$work/stderr"; then
  fail_case "missing GITHUB_OUTPUT" "no explanation on stderr"
else
  echo "ok   missing GITHUB_OUTPUT is explained"
fi

if [[ $failures -ne 0 ]]; then
  echo "$failures failing case(s)"
  exit 1
fi
echo "all cases pass"
