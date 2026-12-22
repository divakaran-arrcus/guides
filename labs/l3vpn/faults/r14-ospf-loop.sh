# r14-ospf-loop: r1 and r2 stop refusing OSPF routes that came from the VPN. Sourced by rung.sh.
VARIANT=base
NODES="r1 r2 r3 r4 r5 r6 r7 ce4 ce5"
break_it() {
  for n in r1 r2; do $L until $n 'show ip route vrf blue 10.2.2.1/32' 'Known via'; done; $L settle
  for n in r1 r2; do v $n 'vrf blue' 'no ip protocol ospf route-map NOT-FROM-VPN'; done
}
fix_it() {
  for n in r1 r2; do v $n 'vrf blue' 'ip protocol ospf route-map NOT-FROM-VPN'; done
  # The filter is applied when a route arrives. Make OSPF send its routes again, or the bad one stays.
  $L settle; for n in r1 r2; do $L vtysh $n 'clear ip ospf vrf blue process'; done; sleep 5
}
look() {
  $L until r1 'show ip route vrf blue 10.2.2.1/32' 'Known via'; $L until r2 'show ip route vrf blue 10.2.2.1/32' 'Known via'; $L settle   # OSPF routes cross over after BGP is up
  $L show r1 'show ip route vrf blue 10.2.2.1/32' | grep -v 'Last update'
  $L show r2 'show ip route vrf blue 10.2.2.1/32' | grep -v 'Last update'
  $L show ce4 'show ip ospf database external 10.2.2.1' | grep -E '^ce4#|Advertising|Route Tag'
  echo "(ce5 goes away)"; echo
  $L sh r5 ip link set r5-c5 down; $L settle
  $L show r1 'show ip route vrf blue 10.2.2.1/32' | grep -v 'Last update'
  $L show r2 'show ip route vrf blue 10.2.2.1/32' | grep -v 'Last update'
  $L run ce4 traceroute -n -w 1 -q 1 -m 8 10.2.2.1
}
