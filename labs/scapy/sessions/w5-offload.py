from scapy.all import *
sa = sr1(IP(dst="203.0.113.2")/TCP(sport=40002, dport=8080, flags="S"), timeout=2)
hex(sa[TCP].chksum)
q = sa[IP].copy()
del q[TCP].chksum
hex(IP(raw(q))[TCP].chksum)
sa[TCP].chksum == IP(raw(q))[TCP].chksum
