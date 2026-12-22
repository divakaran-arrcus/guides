# r20-csc: r2 loses the label entry the customer carrier uses to reach cc2. Sourced by rung.sh.
VARIANT=csc
NODES="r2 r3 r4 r5 r6 r7 cc1 cp1 cc2 ce8 ce9"
break_it() {
  $L sh r2 ip -M route del 30063
}
fix_it() {
  ./csc-labels.sh
}
look() {
  $L run ce8 ping -q -c 3 -W 1 -I 10.8.8.1 10.9.9.1
  $L show cp1 'show ip route vrf cust 10.9.9.0/24' | grep -v 'Last update'
  $L run r2 sh -c 'ip -M route show | grep -vE "^1[56][0-9]{3} "'
  onwire "ce8 ping -c 6 -i 0.3 -W 1 -I 10.8.8.1 10.9.9.1" cc1:cc1-e0 r2:r2-e0
}
