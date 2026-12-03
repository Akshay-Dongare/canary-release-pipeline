#!/bin/sh
# Lets one outside address reach the app's published port. coffee-app-firewall.service runs it
# at boot, before Docker starts. Run it with -h for the details.
set -eu

usage() {
  cat <<'EOF'
Usage: coffee-app-firewall [--check] ADDRESS PORT

Loads the nftables table "coffee-app". Its one rule drops each connection that Docker forwards
to the published PORT, unless it comes from the IPv4 ADDRESS or arrives on one of Docker's own
bridges, so containers still reach the app. The table's chain sees forwarded traffic before
Docker's chains do, and a drop there is final.

  --check  Change nothing. Exit 0 when the table is in place, or 1 when it is not.
EOF
}

say() { echo "coffee-app-firewall: $*"; }
die() {
  say "$*" >&2
  exit 2
}

check=false
case ${1:-} in
  -h | --help)
    usage
    exit 0
    ;;
  --check)
    check=true
    shift
    ;;
esac
if [ $# -ne 2 ]; then
  usage >&2
  exit 2
fi
address=$1
port=$2

if ! echo "$address" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$'; then
  die "'$address' is not an IPv4 address. The app port listens on IPv4 only, so give the one IPv4 address that can reach it."
fi
case $port in
  '' | *[!0-9]*) die "'$port' is not a port number. Give the app's published port, 80 by default." ;;
esac
command -v nft >/dev/null || die "nft is not installed. Install the nftables package, as ansible/provision.yml does."

# Docker marks each connection to a published port ct status dnat, and the original port is PORT.
# The rule stays out of Docker's own tables, since Docker's iptables cannot read native nft rules.
rule="iifname != \"docker0\" iifname != \"br-*\" ip saddr != $address meta l4proto tcp ct status dnat ct original proto-dst $port counter drop"
table="table ip coffee-app {
chain forward {
type filter hook forward priority filter - 1; policy accept;
$rule
}
}"

# The table in place, as nft lists it, without indents or counter values.
current=$(nft list table ip coffee-app 2>/dev/null |
  sed -e 's/^[[:space:]]*//' -e 's/counter packets [0-9]* bytes [0-9]*/counter/')
if [ "$current" = "$table" ]; then
  if ! $check; then
    say "port $port already takes outside connections from $address only"
  fi
  exit 0
fi
if $check; then
  exit 1
fi

# One nft transaction replaces the table, so the port is never open in between.
printf 'add table ip coffee-app\ndelete table ip coffee-app\n%s\n' "$table" | nft -f -
say "port $port now takes outside connections from $address only"
