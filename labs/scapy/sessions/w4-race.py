from scapy.all import *
import threading
send(IP(dst="198.51.100.1")/ICMP(id=0x5ca4, seq=1)); late = sniff(iface="s1-e0", filter="icmp and src host 198.51.100.1", count=1, timeout=2)
late
armed = threading.Event()
t = AsyncSniffer(iface="s1-e0", filter="icmp and src host 198.51.100.1", count=1, started_callback=armed.set)
t.start()
armed.wait(5)
send(IP(dst="198.51.100.1")/ICMP(id=0x5ca4, seq=2))
t.join(timeout=3)
t.results
t.results[0].summary()
