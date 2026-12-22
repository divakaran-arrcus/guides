# r18-opt-b: r4 keeps only the VPN routes it has a VRF for, and it has none. Sourced by rung.sh.
VARIANT=optb
NODES="r2 r4 r5 r6 r7 r8 r9 r10 ce1 ce7"
break_it() {
  v r4 'router bgp 65000' 'address-family ipv4 vpn' 'no bgp retain route-target all'; $L vtysh r4 'clear bgp *'
}
fix_it() {
  v r4 'router bgp 65000' 'address-family ipv4 vpn' 'bgp retain route-target all'; $L vtysh r4 'clear bgp *'
}
look() {
  $L show r2 'show ip route vrf red 10.7.7.0/24' | grep -v 'Last update'
  $L show r4 'show bgp ipv4 vpn summary' 'show bgp ipv4 vpn'
  for n in r6 r8; do $L show $n 'show bgp ipv4 vpn summary' | grep -E '^r|^Neighbor|^(203.0.113.4|192.0.2.12) '; echo; done
  $L show r4 'show mpls table' | grep -E '^r4#|Inbound|^ ---| BGP '
}
