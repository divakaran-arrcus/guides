# r21-boss: three faults at once. Sourced by rung.sh.
VARIANT=extranet
NODES="r1 r2 r3 r4 r5 r6 r7 ce1 ce2 ce4 ce6"
break_it() {
  for r in r3-extcomm r10-transport r16-extranet; do ( . "faults/$r.sh"; break_it ) || exit 1; done
}
fix_it() {
  for r in r3-extcomm r10-transport r16-extranet; do ( . "faults/$r.sh"; fix_it ) || exit 1; done
}
look() {
  $L run ce1 ping -q -c 3 -W 1 -I 10.1.1.1 10.2.2.1
  $L run ce2 ping -q -c 3 -W 1 -I 10.2.2.1 10.1.1.1
  $L show r5 'show ip route vrf red' | grep -vE 'Codes|IPv4 unicast|^$'
  echo; $L show r5 'show bgp ipv4 vpn 10.1.1.0/24' | grep -v 'Last update'
  echo; $L show r2 'show ip route vrf red' | grep -vE 'Codes|IPv4 unicast|^$'
  echo; onwire 'ce1 ping -c 3 -i 0.3 -W 1 -I 10.1.1.1 10.2.2.1' r2:r2-e0 r7:r7-e2
  $L run r7 ip -M route show 16005
}
