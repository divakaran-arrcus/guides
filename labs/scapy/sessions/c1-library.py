import time
t0 = time.monotonic()
from scapy.all import ICMP, IP, conf, sr1
time.monotonic() - t0 < 10
conf.verb
r = sr1(IP(dst="198.51.100.1")/ICMP(), timeout=2)
conf.verb = 0
r = sr1(IP(dst="198.51.100.1")/ICMP(), timeout=2)
r.summary()
