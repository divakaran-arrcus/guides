# r6-no-host-route: r5 sees r2's loopback only inside a /24 summary, not as a host route. Sourced by rung.sh.
VARIANT=base
NODES="r2 r4 r5 r6 r7 ce1 ce2"
break_it() {
  v r5 'ip prefix-list R2 seq 5 permit 203.0.113.2/32' \
    'route-map SUMMARIZED deny 10' 'match ip address prefix-list R2' 'exit' 'route-map SUMMARIZED permit 20' 'exit' \
    'ip protocol isis route-map SUMMARIZED' 'ip route 203.0.113.0/24 192.0.2.10'
}
fix_it() {
  v r5 'no ip protocol isis route-map SUMMARIZED' 'no ip route 203.0.113.0/24 192.0.2.10'
}
look() {
  $L show r5 'show ip route vrf red 10.1.1.0/24' 'show bgp ipv4 vpn 10.1.1.0/24' 'show ip route 203.0.113.2' 'show bgp nexthop 203.0.113.2' | grep -v 'Last update'
  $L run ce2 ping -q -c 3 -W 1 -I 10.2.2.1 10.1.1.1
}
