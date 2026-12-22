# r17-opt-a: r8's two links to r4 are in each other's VRF. Sourced by rung.sh.
VARIANT=opta
NODES="r2 r4 r5 r6 r7 r8 r9 r10 ce1 ce7 ce5 ce10"
break_it() {
  $L sh r8 ip link set dev r8-e0 master blue; $L sh r8 ip link set dev r8-e1 master red
  $L vtysh r4 'clear bgp vrf red *' 'clear bgp vrf blue *'
}
fix_it() {
  $L sh r8 ip link set dev r8-e0 master red; $L sh r8 ip link set dev r8-e1 master blue
  $L vtysh r4 'clear bgp vrf red *' 'clear bgp vrf blue *'
}
look() {
  $L show r2 'show ip route vrf red 10.7.7.0/24' | grep -v 'Last update'
  $L show r4 'show bgp vrf red ipv4 unicast summary' 'show bgp vrf blue ipv4 unicast summary'
  $L show r8 'show interface vrf all brief' | grep -E '^r8#|^Interface|^---|^r8-e[01]' | awk '!s[$0]++'
}
