#!/usr/bin/env bash
# hops.sh — run one ping and show its first echo request as it leaves each interface named.
# usage: ./hops.sh "<node> ping ..." node:ifname [node:ifname ...]
set -u
cd "$(dirname "$0")" || exit 2
[ $# -ge 2 ] || { sed -n '2,3s/^# //p' "$0" >&2; exit 2; }
ping=$1; shift
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
for p in "$@"; do ./lab.sh pcap "${p%%:*}" "${p#*:}" 4 > "$t/$p" & done
sleep 1; ./lab.sh sh $ping >/dev/null 2>&1; wait
for p in "$@"; do
  echo "--- ${p#*:}"
  grep 'echo request' "$t/$p" | head -1 | grep . || echo "(no echo request seen)"
done
