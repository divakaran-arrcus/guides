#!/usr/bin/env bash
# rung.sh — set up one troubleshooting rung and look at it.
#   ./rung.sh <rung> before    boot the rung's lab, healthy, and run its show commands
#   ./rung.sh <rung> broken    boot it, break it, look
#   ./rung.sh <rung> fixed     boot it, break it, fix it, look
# It replaces any lab that is up in this slot. The lab stays up afterwards, so you can dig further with ./lab.sh. Rungs are in faults/<rung>.sh.
set -u
cd "$(dirname "$0")" || exit 2
L=./lab.sh
[ $# -eq 2 ] && [ -f "faults/$1.sh" ] || { sed -n '2,6s/^# \{0,1\}//p' "$0" >&2; exit 2; }

v() {  # configure a node; stop if FRR rejects a line
  local n=$1 out; shift
  out=$($L vtysh "$n" 'configure terminal' "$@" 2>&1)
  ! grep -E '% (Unknown|Command|Ambiguous)|rror' <<< "$out" >&2 || exit 1
}
vpn_label() { $L vtysh "$1" "show bgp ipv4 vpn $2" | awk '/Remote labels/ {print $3; exit}'; }   # as <node> learned it
vrfconf() {  # a VRF's route distinguisher and route targets
  echo "$1# show running-config        (router bgp ... vrf $2, ipv4 unicast)"
  $L vtysh "$1" 'show running-config' | sed -n "/^router bgp .* vrf $2\$/,/^exit/p" | sed -n '/ipv4 unicast/,/exit-address/p' | grep -E 'rd vpn|rt vpn|export vpn|import vpn'; echo
}
onwire() { ./hops.sh "$@"; }   # the labels a ping carries at each point

# One run per slot at a time. A run called by another (run-capture.sh runs rung.sh) uses the caller's lock.
if [ -z "${LAB_LOCKED:-}" ]; then
  exec 9> "${TMPDIR:-/tmp}/l3vpn-lab-u$(id -u)s${LAB_SLOT:-0}.lock"
  flock -n 9 || { echo "rung.sh: slot ${LAB_SLOT:-0} is busy with another run; wait for it, or set another LAB_SLOT" >&2; exit 2; }
  export LAB_LOCKED=1
fi

. "faults/$1.sh"
$L down
$L up -v "$VARIANT" $NODES || exit
[ "$VARIANT" != csc ] || ./csc-labels.sh || exit
$L wait-converged || exit
case $2 in
  before) ;;
  broken) break_it; $L settle ;;
  fixed) break_it; $L settle; fix_it; $L wait-converged ;;
  *) echo "rung.sh: before, broken or fixed" >&2; exit 2 ;;
esac
look
