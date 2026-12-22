# r9-ldp: LDP is not enabled on r2's core interface. Sourced by rung.sh.
VARIANT=ldp
NODES="r2 r4 r5 r6 r7 ce1 ce2"
break_it() {
  v r2 'mpls ldp' 'address-family ipv4' 'no interface r2-e0'
}
fix_it() {
  v r2 'mpls ldp' 'address-family ipv4' 'interface r2-e0'
}
look() {
  $L show r2 'show ip route vrf red 10.2.2.0/24' 'show ip route 203.0.113.5/32' 'show mpls ldp neighbor' 'show mpls ldp interface' | grep -v 'Last update'
  $L run ce1 ping -q -c 3 -W 1 -I 10.1.1.1 10.2.2.1
}
