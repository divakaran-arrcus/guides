# r3-extcomm: r2 stops sending extended communities to the route reflector. Sourced by rung.sh.
VARIANT=base
NODES="r2 r4 r5 r6 r7 ce1 ce2"
break_it() {
  # Take the session down first. FRR matches a withdrawal against the RTs of the current path, so if the
  # RTs just vanished from a live route, r5 would keep the copy it had already imported.
  v r2 'router bgp 65000' 'neighbor 203.0.113.6 shutdown'; $L settle
  v r2 'router bgp 65000' 'address-family ipv4 vpn' 'no neighbor 203.0.113.6 send-community extended'
  v r2 'router bgp 65000' 'no neighbor 203.0.113.6 shutdown'
  $L until r5 'show bgp ipv4 vpn 10.1.1.0/24' 'Remote labels'
}
fix_it() {
  v r2 'router bgp 65000' 'address-family ipv4 vpn' 'neighbor 203.0.113.6 send-community extended'
}
look() {
  $L show r5 'show ip route vrf red 10.1.1.0/24' 'show bgp ipv4 vpn 10.1.1.0/24'
  $L show r6 'show bgp ipv4 vpn 10.1.1.0/24'
  $L show r2 'show bgp neighbors 203.0.113.6' | grep -E '^r2#|^ For address family|ommunity attribute'
}
