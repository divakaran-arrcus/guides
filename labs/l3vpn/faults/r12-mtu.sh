# r12-mtu: the core link r7-r4 drops to an MTU of 1500. Sourced by rung.sh.
VARIANT=base
NODES="r2 r4 r5 r6 r7 ce1 ce2"
break_it() {
  $L sh r7 ip link set r7-e2 mtu 1500; $L sh r4 ip link set r4-e1 mtu 1500
}
fix_it() {
  $L sh r7 ip link set r7-e2 mtu 9000; $L sh r4 ip link set r4-e1 mtu 9000
}
look() {
  $L run ce1 ping -q -c 3 -W 1 -I 10.1.1.1 10.2.2.1
  $L run ce1 ping -q -c 3 -W 1 -s 1472 -I 10.1.1.1 10.2.2.1
  $L run ce1 ping -q -c 3 -W 1 -s 1464 -I 10.1.1.1 10.2.2.1
  $L show r7 'show isis neighbor'
  $L run r7 ip link show r7-e2
}
