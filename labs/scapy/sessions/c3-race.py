from scapy.all import *
import threading, time
BPF = "icmp and src host 198.51.100.1"
def got_reply(s, i):
    time.sleep(1)
    s.stop()
    return any(p[ICMP].type == 0 and p[ICMP].seq == i for p in s.results)

def naive(i):
    s = AsyncSniffer(iface="s1-e0", filter=BPF)
    s.start()
    send(IP(dst="198.51.100.1")/ICMP(id=0x5ca9, seq=i), verbose=False)
    return got_reply(s, i)

def armed(i):
    ready = threading.Event()
    s = AsyncSniffer(iface="s1-e0", filter=BPF, started_callback=ready.set)
    s.start()
    if not ready.wait(5):
        raise RuntimeError("sniffer did not start")
    send(IP(dst="198.51.100.1")/ICMP(id=0x5ca9, seq=i), verbose=False)
    return got_reply(s, i)

n = sum(naive(i) for i in range(20))
a = sum(armed(i) for i in range(20))
print(f"naive {n}/20, armed {a}/20")
