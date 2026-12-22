from scapy.all import *
r = sr1(IP(dst="203.0.113.2")/ICMP(id=0x5ca3), timeout=2)
r.summary()
r[IP].src, r[ICMP].type
ans, unans = sr(IP(dst=["203.0.113.2", "198.51.100.77"])/ICMP(id=0x5ca3, seq=[1, 2]), timeout=2)
ans
unans
for snd, rcv in ans:
    print(snd[IP].dst, snd[ICMP].seq, "->", rcv[IP].src, rcv[ICMP].seq, rcv.answers(snd))

snd, rcv = ans[0]
snd.hashret() == rcv.hashret()
ans, unans = sr(IP(dst="198.51.100.77")/ICMP(id=0x5ca3), timeout=1, retry=2)
