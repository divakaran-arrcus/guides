from scapy.all import *
pk = sniff(iface="s1-e0", filter="ether dst 01:80:c2:00:00:14", count=2, timeout=10)
pk
pk.summary()
pk = sniff(iface="s1-e0", count=1, lfilter=lambda x: x.haslayer(LLC), prn=lambda x: x.summary(), timeout=10)
pk = sniff(iface="s1-e0", filter="ether dst 01:80:c2:00:00:14", timeout=7, store=False, prn=lambda x: print("hello from", x.src))
pk
