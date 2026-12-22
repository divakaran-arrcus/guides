# r15-hub: r2's spoke VRF also imports the spoke route target. Sourced by rung.sh.
VARIANT=hub
NODES="r1 r2 r3 r4 r5 r6 r7 ce1 ce2 ce3"
break_it() {
  v r2 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'rt vpn import 65000:101 65000:102'
}
fix_it() {
  v r2 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'rt vpn import 65000:101'
}
look() {
  $L run ce1 traceroute -n -w 1 -q 1 -s 10.1.1.1 10.2.2.1
  $L show r2 'show bgp vrf red ipv4 unicast 10.2.2.0/24' | grep -v 'Last update'
  vrfconf r2 red
}
