from scapy.all import *
send(IP(dst="198.51.100.1")/ICMP(id=0x5ca1, seq=1))
sendp(Ether(dst="02:00:00:00:01:00")/IP(dst="198.51.100.1")/ICMP(id=0x5ca1, seq=2), iface="s1-e0")
getmacbyip("198.51.100.1")
a = srp1(Ether(dst="ff:ff:ff:ff:ff:ff")/ARP(pdst="198.51.100.1"), iface="s1-e0", timeout=2)
a.summary()
a[ARP].hwsrc
