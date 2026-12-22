# r10-transport: r7's kernel loses its label entry for r5. Sourced by rung.sh.
VARIANT=base
NODES="r2 r4 r5 r6 r7 ce1 ce2"
break_it() {
  $L sh r7 ip -M route del 16005
}
fix_it() {
  $L sh r7 ip -M route replace 16005 as 16005 via inet 192.0.2.9 dev r7-e2
}
look() {
  $L run ce1 ping -q -c 3 -W 1 -I 10.1.1.1 10.2.2.1
  $L show r2 'show ip route vrf red 10.2.2.0/24' | grep -v 'Last update'
  $L show r7 'show mpls table' | grep -E '^r7#|Inbound|^ ---| 16005 '
  echo; $L run r7 ip -M route show 16005
  onwire "ce1 ping -c 6 -i 0.3 -W 1 -I 10.1.1.1 10.2.2.1" r2:r2-e0 r7:r7-e2
}
