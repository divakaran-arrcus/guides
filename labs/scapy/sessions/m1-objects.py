from scapy.all import *
p = IP(dst="203.0.113.2")
p
type(p)
p.dst
p.ttl
p.ttl = 32
p
ls(IP)
p.show()
