#!/usr/bin/env bash
# Tests for ansible/files/coffee-app-firewall.sh, against a fake nft.
set -u

root="$(cd "$(dirname "$0")/.." && pwd)"
script="$root/ansible/files/coffee-app-firewall.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

fail_case() {
  echo "FAIL $1: $2"
  failures=$((failures + 1))
}

ok() { echo "ok   $1"; }

# The fake nft lists $work/table when it exists, as nft 1.0.9 does, and records each batch that
# nft -f reads. It refuses the batch when $work/refuse exists.
mkdir -p "$work/bin" "$work/no-nft"
cat >"$work/bin/nft" <<'EOF'
#!/bin/sh
work=$(dirname "$(dirname "$0")")
case "$*" in
  "list table ip coffee-app")
    if [ -f "$work/table" ]; then cat "$work/table"; exit 0; fi
    echo "Error: No such file or directory" >&2
    exit 1
    ;;
  "-f -")
    cat >>"$work/batches"
    if [ -f "$work/refuse" ]; then echo "Error: Could not process rule: Operation not permitted" >&2; exit 1; fi
    exit 0
    ;;
esac
echo "fake nft: unexpected arguments: $*" >&2
exit 3
EOF
chmod +x "$work/bin/nft"

# listing <address> <port>: the table as nft 1.0.9 lists it, counters and all.
listing() {
  printf 'table ip coffee-app {\n\tchain forward {\n\t\ttype filter hook forward priority filter - 1; policy accept;\n'
  printf '\t\tiifname != "docker0" iifname != "br-*" ip saddr != %s meta l4proto tcp ct status dnat ct original proto-dst %s counter packets 14 bytes 840 drop\n' "$1" "$2"
  printf '\t}\n}\n'
}

# run <PATH> <args>...: runs the script, with stdout in $work/out, stderr in $work/err, and the
# exit status in $status.
run() {
  local path=$1
  shift
  rm -f "$work/batches"
  env -i PATH="$path" sh "$script" "$@" >"$work/out" 2>"$work/err"
  status=$?
}
fake="$work/bin:/usr/bin:/bin"

# expect <name> <status> <file> <text>: the run exited with <status>, and <file> holds <text>.
expect() {
  if [[ $status -eq $2 ]] && grep -qF -- "$4" "$work/$3"; then
    ok "$1"
  else
    fail_case "$1" "exit $status; stdout: $(cat "$work/out"); stderr: $(cat "$work/err")"
  fi
}

run "$fake" -h
expect "-h prints the usage" 0 out "Usage: coffee-app-firewall [--check] ADDRESS PORT"

run "$fake" 203.0.113.5
expect "a missing port prints the usage and fails" 2 err "Usage: coffee-app-firewall [--check] ADDRESS PORT"

run "$fake" 2001:db8::7 80
expect "an IPv6 address is refused, with the reason" 2 err \
  "coffee-app-firewall: '2001:db8::7' is not an IPv4 address. The app port listens on IPv4 only, so give the one IPv4 address that can reach it."

run "$fake" 203.0.113.5 http
expect "a port that is not a number is refused" 2 err \
  "coffee-app-firewall: 'http' is not a port number. Give the app's published port, 80 by default."

run "$work/no-nft:/usr/bin:/bin" 203.0.113.5 80
expect "a host without nft is told to install it" 2 err \
  "coffee-app-firewall: nft is not installed. Install the nftables package, as ansible/provision.yml does."

listing 203.0.113.5 80 >"$work/table"
run "$fake" --check 203.0.113.5 80
if [[ $status -eq 0 && ! -s $work/out && ! -e $work/batches ]]; then
  ok "--check passes on the table in place, whatever its counters say"
else
  fail_case "--check passes on the table in place" "exit $status; $(cat "$work/out" "$work/err")"
fi

run "$fake" 203.0.113.5 80
if [[ $status -eq 0 && ! -e $work/batches ]] &&
  grep -qxF "coffee-app-firewall: port 80 already takes outside connections from 203.0.113.5 only" "$work/out"; then
  ok "a table already in place is left alone"
else
  fail_case "a table already in place is left alone" "exit $status; $(cat "$work/out" "$work/err")"
fi

for stale in "198.51.100.7 80" "203.0.113.5 8080"; do
  # shellcheck disable=SC2086
  listing $stale >"$work/table"
  run "$fake" --check 203.0.113.5 80
  if [[ $status -eq 1 && ! -e $work/batches ]]; then
    ok "--check fails on a table for $stale"
  else
    fail_case "--check fails on a table for $stale" "exit $status; $(cat "$work/out" "$work/err")"
  fi
done

rm -f "$work/table"
run "$fake" --check 203.0.113.5 80
if [[ $status -eq 1 && ! -s $work/err ]]; then
  ok "--check fails quietly when there is no table"
else
  fail_case "--check fails quietly when there is no table" "exit $status; $(cat "$work/out" "$work/err")"
fi

run "$fake" 203.0.113.5 80
printf '%s\n' 'add table ip coffee-app' 'delete table ip coffee-app' 'table ip coffee-app {' 'chain forward {' \
  'type filter hook forward priority filter - 1; policy accept;' \
  'iifname != "docker0" iifname != "br-*" ip saddr != 203.0.113.5 meta l4proto tcp ct status dnat ct original proto-dst 80 counter drop' \
  '}' '}' >"$work/want"
if [[ $status -eq 0 ]] && cmp -s "$work/want" "$work/batches" &&
  grep -qxF "coffee-app-firewall: port 80 now takes outside connections from 203.0.113.5 only" "$work/out"; then
  ok "a missing table is loaded in one nft transaction that replaces any old one"
else
  fail_case "a missing table is loaded in one transaction" "exit $status; $(cat "$work/out" "$work/err"); batch: $(cat "$work/batches" 2>/dev/null)"
fi

listing 198.51.100.7 80 >"$work/table"
run "$fake" 203.0.113.5 80
if [[ $status -eq 0 ]] && cmp -s "$work/want" "$work/batches"; then
  ok "a table for another address is replaced"
else
  fail_case "a table for another address is replaced" "exit $status; batch: $(cat "$work/batches" 2>/dev/null)"
fi

touch "$work/refuse"
run "$fake" 203.0.113.5 80
if [[ $status -ne 0 ]] && grep -qF "Operation not permitted" "$work/err" && ! grep -q "now takes" "$work/out"; then
  ok "a batch that nft refuses fails the run, with nft's error"
else
  fail_case "a batch that nft refuses fails the run" "exit $status; $(cat "$work/out" "$work/err")"
fi
rm -f "$work/refuse"

if [[ $failures -ne 0 ]]; then
  echo "$failures failing case(s)"
  exit 1
fi
echo "all cases pass"
