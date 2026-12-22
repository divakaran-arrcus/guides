# r4-af: VPNv4 is not activated on r5's session to the route reflector. Sourced by rung.sh.
VARIANT=base
NODES="r2 r4 r5 r6 r7 ce1 ce2"
break_it() {
  v r5 'router bgp 65000' 'address-family ipv4 vpn' 'no neighbor 203.0.113.6 activate'
}
fix_it() {
  v r5 'router bgp 65000' 'address-family ipv4 vpn' 'neighbor 203.0.113.6 activate'
}
look() {
  $L show r5 'show ip route vrf red 10.1.1.0/24' 'show bgp vrf default summary' 'show bgp ipv4 vpn 10.1.1.0/24'
  $L show r5 'show bgp neighbors 203.0.113.6' | grep -E '^r5#|BGP state|Address Family IPv. VPN:|For address family'
}
