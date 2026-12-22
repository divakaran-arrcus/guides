from scapy.all import *
p = Ether(src="02:00:00:00:99:00", dst="02:00:00:00:01:00")/IP(src="198.51.100.100", dst="203.0.113.2", id=1)/TCP(sport=40000, dport=8080, seq=1000, flags="S")/Raw(b"hello")
p.show()
p.show2()
q = p.copy()
q[IP].len = 99
q[IP].chksum = 0x1234
b = Ether(raw(q))
b[IP].len, hex(b[IP].chksum)
