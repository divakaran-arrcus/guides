# r11-php-label: r5's kernel loses the label entry for VRF red. Sourced by rung.sh.
VARIANT=base
NODES="r2 r4 r5 r6 r7 ce1 ce2"
break_it() {
  $L sh r5 ip -M route del "$(vpn_label r2 10.2.2.0/24)"
}
fix_it() {
  $L sh r5 ip -M route replace "$(vpn_label r2 10.2.2.0/24)" dev red
}
look() {
  $L run ce1 ping -q -c 3 -W 1 -I 10.1.1.1 10.2.2.1
  $L show r2 'show bgp ipv4 vpn 10.2.2.0/24' | grep -v 'Last update'
  $L show r5 'show mpls table' | grep -E '^r5#|Inbound|^ ---| BGP '
  echo; $L run r5 sh -c 'ip -M route show | grep -vE "^1[56][0-9]{3} "'
  onwire "ce1 ping -c 6 -i 0.3 -W 1 -I 10.1.1.1 10.2.2.1" r4:r4-e2 r5:r5-c2
}
