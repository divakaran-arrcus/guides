# r5-rd: r1 and r2 use the same RD for VRF blue. Sourced by rung.sh.
VARIANT=base
NODES="r1 r2 r3 r4 r5 r6 r7 ce4 ce5"
break_it() {
  v r2 'router bgp 65000 vrf blue' 'address-family ipv4 unicast' 'rd vpn export 65000:12'
}
fix_it() {
  v r2 'router bgp 65000 vrf blue' 'address-family ipv4 unicast' 'rd vpn export 65000:22'
}
look() {
  $L show r6 'show bgp ipv4 vpn 10.1.1.1/32' | grep -v 'Last update'
  $L show r5 'show bgp ipv4 vpn 10.1.1.1/32' | grep -v 'Last update'
}
