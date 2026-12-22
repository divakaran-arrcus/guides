# r19-opt-c: the r4-r8 session carries PE loopbacks as plain IPv4 unicast, without labels. Sourced by rung.sh.
VARIANT=optc
NODES="r2 r4 r5 r6 r7 r8 r9 r10 ce1 ce7"
break_it() {
  v r4 'router bgp 65000' 'address-family ipv4 labeled-unicast' 'no neighbor 192.0.2.13 activate' 'exit-address-family' 'address-family ipv4 unicast' 'neighbor 192.0.2.13 activate'
  v r8 'router bgp 65001' 'address-family ipv4 labeled-unicast' 'no neighbor 192.0.2.12 activate' 'exit-address-family' 'address-family ipv4 unicast' 'neighbor 192.0.2.12 activate'
  # r6 can no longer reach r10. The VPNv4 session would last until its hold timer ends, three minutes; end it now.
  $L settle; $L vtysh r6 'clear bgp 203.0.113.10'
}
fix_it() {
  v r4 'router bgp 65000' 'address-family ipv4 unicast' 'no neighbor 192.0.2.13 activate' 'exit-address-family' 'address-family ipv4 labeled-unicast' 'neighbor 192.0.2.13 activate'
  v r8 'router bgp 65001' 'address-family ipv4 unicast' 'no neighbor 192.0.2.12 activate' 'exit-address-family' 'address-family ipv4 labeled-unicast' 'neighbor 192.0.2.12 activate'
}
look() {
  $L run ce1 ping -q -c 3 -W 1 -I 10.1.1.1 10.7.7.1
  $L show r2 'show ip route vrf red 10.7.7.0/24' 'show bgp ipv4 vpn 10.7.7.0/24' 'show ip route 203.0.113.10/32' | grep -v 'Last update'
  $L show r6 'show bgp ipv4 vpn summary' | grep -E '^r6#|^Neighbor|^203.0.113.10 '; echo
  $L show r4 'show bgp summary' | grep -E '^r4#|Summary:|^Neighbor|^(192.0.2.13|203.0.113.6) '; echo
  $L show r4 'show bgp ipv4 labeled-unicast 203.0.113.10/32' | grep -v 'Last update'
  $L show r4 'show mpls table' | grep -E '^r4#|Inbound|^ ---| BGP '
}
