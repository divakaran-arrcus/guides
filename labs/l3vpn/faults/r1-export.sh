# r1-export: r2 stops exporting VRF red to VPNv4. Sourced by rung.sh.
VARIANT=base
NODES="r2 r4 r5 r6 r7 ce1 ce2"
break_it() {
  v r2 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'no export vpn'
}
fix_it() {
  v r2 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'export vpn'
}
look() {
  $L show r5 'show ip route vrf red 10.1.1.0/24'
  $L show r2 'show ip route vrf red 10.1.1.0/24' 'show bgp ipv4 vpn 10.1.1.0/24' | grep -v '^$'
  vrfconf r2 red
  $L run ce2 ping -q -c 3 -W 1 -I 10.2.2.1 10.1.1.1
}
