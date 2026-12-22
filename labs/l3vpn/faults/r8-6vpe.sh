# r8-6vpe: r5 loses its IPv6 loopback address. Sourced by rung.sh.
VARIANT=base
NODES="r2 r4 r5 r6 r7 ce1 ce2"
break_it() {
  v r5 'interface lo' 'no ipv6 address 2001:db8::5/128'; $L vtysh r5 'clear bgp *'
}
fix_it() {
  v r5 'interface lo' 'ipv6 address 2001:db8::5/128'; $L vtysh r5 'clear bgp *'
}
look() {
  v r5 'log file /tmp/bgp.log'; sleep 5   # BGP retries every 2 s; give a failing session time to say why
  $L show r5 'show bgp vrf default summary' 'show ip route vrf red 10.1.1.0/24' 'show ipv6 route vrf red 2001:db8:101::/64'
  $L show r5 'show bgp neighbors 203.0.113.6' | grep -E '^r5#|BGP state|Last reset|Notification|Message:|reason'
$L show r6 'show bgp neighbors 203.0.113.5' | grep -E '^r6#|BGP state|Last reset|Notification|Message:|reason'
  echo "r5: BGP's log, one of each message"; $L sh r5 grep 'BGP: ' /tmp/bgp.log | grep -E 'IPv6 address|NOTIFICATION' | sed -E 's/^[^[]*(\[[A-Z0-9-]+\])?(\[EC [0-9]+\])? *//' | sort -u
}
