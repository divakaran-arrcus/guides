#!/usr/bin/env bash
# csc-labels.sh — carrier's carrier only: install the labels FRR can't signal on a PE-CE link.
#
# In a real network, BGP labeled unicast (RFC 8277) or LDP between the PE and the customer carrier's
# edge router hands out these labels. FRR supports neither inside a VRF, so this script does it by hand:
#   30063 = "towards cc2's loopback", used cp1 -> cc1 -> r2
#   30062 = "towards cp1's loopback", used cc2 -> r5
# Everything else on the path is a label FRR allocated itself; the script reads those first.
set -eu
cd "$(dirname "$0")"
L=./lab.sh
A=203.0.113.62 B=203.0.113.63            # cp1 and cc2, the customer carrier's two PEs
$L until r2 "show ip route vrf carrier $B/32" 'label' 60
$L until r5 "show ip route vrf carrier $A/32" 'label' 60
$L until cc1 "show mpls ldp binding $A/32" 'imp-null' 60

encap() { $L sh "$1" ip route show vrf carrier "$2" | sed -n 's/.*encap mpls *\([0-9/]*\) via \([0-9.]*\) dev \([^ ]*\).*/\1 \2 \3/p'; }
read -r up via dev <<< "$(encap r2 $B)"          # transport label / r5's VPN label
read -r dn via5 dev5 <<< "$(encap r5 $A)"        # transport label / r2's VPN label
cc1l=$($L vtysh cc1 "show mpls ldp binding $A/32" | awk '/ipv4/{print $4; exit}')

# cp1 -> cc2
$L sh cp1 vtysh -c 'configure terminal' -c "ip route $B/32 172.16.23.1 label 30063"
$L sh cc1 ip -M route replace 30063 as 30063 via inet 172.16.21.1 dev cc1-e0
$L sh r2  ip -M route replace 30063 as "$up" via inet "$via" dev "$dev"
# cc2 -> cp1: r2 must swap to the label cc1 expects instead of popping
$L sh cc2 vtysh -c 'configure terminal' -c "ip route $A/32 172.16.22.1 label 30062"
$L sh r5  ip -M route replace 30062 as "$dn" via inet "$via5" dev "$dev5"
$L sh r2  ip -M route replace "${dn##*/}" as "$cc1l" via inet 172.16.21.2 dev r2-c21
