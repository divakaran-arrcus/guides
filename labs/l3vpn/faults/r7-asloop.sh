# r7-asloop: r5 sends VPN routes to ce2 without as-override. Sourced by rung.sh.
VARIANT=base
NODES="r2 r4 r5 r6 r7 ce1 ce2"
break_it() {
  v r5 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'no neighbor 172.16.2.2 as-override'
}
fix_it() {
  v r5 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'neighbor 172.16.2.2 as-override'
}
look() {
  $L show r5 'show ip route vrf red 10.1.1.0/24' 'show bgp vrf red ipv4 unicast neighbors 172.16.2.2 advertised-routes'
  $L show ce2 'show ip bgp'
  $L run ce2 ping -q -c 3 -W 1 -I 10.2.2.1 10.1.1.1
}
