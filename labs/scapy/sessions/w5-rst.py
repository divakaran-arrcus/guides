from scapy.all import *
import threading, time
armed = threading.Event()
t = AsyncSniffer(iface="s1-e0", filter="tcp port 8080", started_callback=armed.set)
t.start()
armed.wait(5)
sa = sr1(IP(dst="203.0.113.2")/TCP(sport=40000, dport=8080, flags="S", seq=1000), timeout=2)
sa.summary()
time.sleep(1)               # let the last segments through before stopping the sniffer
pk = t.stop()
for p in pk:
    print(p[IP].src, "->", p[IP].dst, p[TCP].flags)

