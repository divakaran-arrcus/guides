from scapy.all import *
b = raw(Ether(src="02:00:00:00:99:00", dst="02:00:00:00:01:00")/IP(dst="203.0.113.2")/TCP(dport=8080, flags="S"))
b[:20]
p = Ether(b)
p.haslayer(TCP)
p.haslayer(UDP)
p[TCP].dport
p.getlayer(IP).dst
p[UDP]
p.summary()
p.sprintf("%IP.src% -> %IP.dst% %TCP.flags%")
cut = Ether(b[:40])
cut.summary()
cut.show()
junk = Ether(b"\xff" * 20)
junk.show()
