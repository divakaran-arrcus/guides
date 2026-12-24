from scapy.all import *
t = AsyncSniffer(iface="s1-e0", filter="ether dst 01:80:c2:00:00:14", timeout=5)
t = AsyncSniffer(iface="s1-e0", filter="ether dst 01:80:c2:00:00:14")
t.start()
t.join(timeout=4)
t.running
pk = t.stop()
t.running
pk
