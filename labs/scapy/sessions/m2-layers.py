from scapy.all import *
p = Ether(src="02:00:00:00:99:00", dst="02:00:00:00:01:00")/IP(dst="203.0.113.2")/UDP(sport=1234, dport=53)
p
p[Ether].type
p[IP].proto
p.summary()
dns = DNS(rd=1, qd=DNSQR(qname="lab.example"))
q = Ether(raw(p/dns))
q.summary()
odd = Ether(raw(Ether(src="02:00:00:00:99:00", dst="02:00:00:00:01:00")/IP(dst="203.0.113.2")/UDP(sport=1234, dport=9999)/dns))
odd.summary()
odd[UDP].payload
bind_layers(UDP, DNS, dport=9999)
odd = Ether(raw(odd))
odd.summary()
short = Ether(raw(Ether(src="02:00:00:00:99:00", dst="02:00:00:00:01:00")/IP(dst="203.0.113.2")/ICMP()) + b"\x00" * 10)
short.show()
