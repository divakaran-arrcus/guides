from scapy.all import *
s = IP(dst="203.0.113.0/30")/ICMP(seq=[1, 2])
s
len(list(s))
for p in s:
    print(p.dst, p[ICMP].seq)

pl = PacketList(list(s))
pl
pl.summary()
pl[0]
