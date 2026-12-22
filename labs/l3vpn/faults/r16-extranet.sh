# r16-extranet: r2's VRF red imports the route target meant for the services VRF. Sourced by rung.sh.
VARIANT=extranet
NODES="r1 r2 r4 r5 r6 r7 r3 ce1 ce4 ce6"
break_it() {
  v r2 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'rt vpn import 65000:100 65000:300 65000:310'
}
fix_it() {
  v r2 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'rt vpn import 65000:100 65000:300'
}
look() {
  $L show r2 'show ip route vrf red' | grep -vE 'Codes|IPv4 unicast|^$'
  echo; $L show r2 'show bgp ipv4 vpn 10.200.1.1/32' | grep -v 'Last update'
  vrfconf r2 red
  $L run ce1 ping -q -c 3 -W 1 -I 10.100.1.1 10.250.6.1
}
