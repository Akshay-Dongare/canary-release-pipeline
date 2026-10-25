#!/usr/bin/env bash
# Runs one test suite, passes its output and exit status through, and writes the results to the
# job summary: run-suite.sh TITLE COMMAND [ARG...]
set -uo pipefail

if [[ $# -lt 2 ]]; then
  echo "::error::Usage: run-suite.sh TITLE COMMAND [ARG...]" >&2
  exit 2
fi
title=$1
shift

out="$(mktemp)"
trap 'rm -f "$out"' EXIT
"$@" >"$out" 2>&1
status=$?
cat "$out"

if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
  passed="$(grep -c '^ok ' "$out")"
  failed="$(grep -c '^FAIL ' "$out")"
  {
    if [[ $status -eq 0 ]]; then echo "### $title: passed"; else echo "### $title: failed"; fi
    if [[ $((passed + failed)) -gt 0 ]]; then echo "$passed passed, $failed failed"; fi
    echo
    # Five tildes: longer than any fence the suites print, so their output cannot end the block.
    echo '~~~~~'
    tail -n 200 "$out"
    echo '~~~~~'
    echo
  } >>"$GITHUB_STEP_SUMMARY"
fi
exit "$status"
