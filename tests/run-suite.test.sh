#!/usr/bin/env bash
# Tests for scripts/ci/run-suite.sh.
set -u

root="$(cd "$(dirname "$0")/.." && pwd)"
script="$root/scripts/ci/run-suite.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

fail_case() {
  echo "FAIL $1: $2"
  failures=$((failures + 1))
}

ok() { echo "ok   $1"; }

# A fake suite: prints its arguments as result lines and exits with $FAKE_EXIT.
cat >"$work/suite" <<'EOF'
#!/usr/bin/env bash
for line in "$@"; do echo "$line"; done
exit "${FAKE_EXIT:-0}"
EOF
chmod +x "$work/suite"

run() {
  : >"$work/summary"
  env -i PATH="$PATH" GITHUB_STEP_SUMMARY="$work/summary" "$@" >"$work/out" 2>&1
}

if run "$script" "Release scripts" "$work/suite" "ok   one" "ok   two" && grep -q "ok   two" "$work/out" &&
  grep -q "^### Release scripts: passed" "$work/summary" && grep -q "2 passed, 0 failed" "$work/summary" &&
  grep -q "ok   one" "$work/summary"; then
  ok "a passing suite passes and writes its results to the summary"
else
  fail_case "a passing suite passes and writes its results to the summary" "$(cat "$work/out" "$work/summary")"
fi

run env FAKE_EXIT=3 "$script" "Canary gate" "$work/suite" "ok   one" "FAIL two: broke"
status=$?
if [[ $status -eq 3 ]] && grep -q "^### Canary gate: failed" "$work/summary" &&
  grep -q "1 passed, 1 failed" "$work/summary" && grep -q "FAIL two: broke" "$work/summary"; then
  ok "a failing suite keeps its exit status and shows the failure"
else
  fail_case "a failing suite keeps its exit status and shows the failure" "exit $status: $(cat "$work/summary")"
fi

run "$script" "Monitoring" "$work/suite" "Ran 29 tests" "OK"
if grep -q "^### Monitoring: passed" "$work/summary" && ! grep -q "passed, " "$work/summary" &&
  grep -q "Ran 29 tests" "$work/summary"; then
  ok "a suite without ok or FAIL lines gets no counts"
else
  fail_case "a suite without ok or FAIL lines gets no counts" "$(cat "$work/summary")"
fi

run "$script" "Fences" "$work/suite" '~~~~ not the end' "ok   after"
if [[ $(grep -c '^~~~~~$' "$work/summary") -eq 2 ]] && grep -q "ok   after" "$work/summary"; then
  ok "output containing a fence cannot close the summary's block"
else
  fail_case "output containing a fence cannot close the summary's block" "$(cat "$work/summary")"
fi

if env -i PATH="$PATH" "$script" "No summary" "$work/suite" "ok   alone" >"$work/out" 2>&1 &&
  grep -q "ok   alone" "$work/out"; then
  ok "without GITHUB_STEP_SUMMARY the suite still runs"
else
  fail_case "without GITHUB_STEP_SUMMARY the suite still runs" "$(cat "$work/out")"
fi

if run "$script" "Nothing"; then
  fail_case "a missing command is refused" "exit 0"
elif grep -q "Usage" "$work/out"; then
  ok "a missing command is refused with the usage"
else
  fail_case "a missing command is refused" "$(cat "$work/out")"
fi

if [[ $failures -ne 0 ]]; then
  echo "$failures failing case(s)"
  exit 1
fi
echo "all cases pass"
