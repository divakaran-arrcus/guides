# r13-soo: r1 and r2 stop tagging the two-router site with a Site of Origin. Sourced by rung.sh.
VARIANT=base
NODES="r1 r2 r3 r6 r7 ce3 ce11"
break_it() {
  v r1 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'no neighbor 172.16.3.2 soo'; v r2 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'no neighbor 172.16.11.2 soo'
}
fix_it() {
  v r1 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'neighbor 172.16.3.2 soo 65000:3'; v r2 'router bgp 65000 vrf red' 'address-family ipv4 unicast' 'neighbor 172.16.11.2 soo 65000:3'
}
look() {
  $L run ce11 traceroute -n -w 1 -q 1 -s 10.3.11.1 10.3.3.1
  $L show ce11 'show ip bgp'
  $L show r2 'show bgp ipv4 vpn 10.3.3.0/24' | grep -v 'Last update'
}
