# r2-rt: r5 imports a route target nobody exports. Sourced by rung.sh.
VARIANT=base
NODES="r2 r4 r5 r6 r7 ce1 ce2"
break_it() {
  v r5 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'no rt vpn import 65000:100' 'rt vpn import 65000:110'
}
fix_it() {
  v r5 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'no rt vpn import 65000:110' 'rt vpn import 65000:100'
}
look() {
  $L show r5 'show ip route vrf red 10.1.1.0/24' 'show bgp ipv4 vpn 10.1.1.0/24' | grep -v '^$'
  vrfconf r5 red
  $L run ce2 ping -q -c 3 -W 1 -I 10.2.2.1 10.1.1.1
}
