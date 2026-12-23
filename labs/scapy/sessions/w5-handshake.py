from scapy.all import *
import threading, time
ip = IP(dst="203.0.113.2")
sa = sr1(ip/TCP(sport=40001, dport=8080, flags="S", seq=1000), timeout=2)
sa.summary()
send(ip/TCP(sport=40001, dport=8080, flags="A", seq=sa.ack, ack=sa.seq + 1))
armed = threading.Event()
t = AsyncSniffer(iface="s1-e0", filter="tcp and src host 203.0.113.2 and port 40001", started_callback=armed.set)
t.start()
armed.wait(5)
req = b"GET / HTTP/1.0\r\nHost: 203.0.113.2\r\n\r\n"
send(ip/TCP(sport=40001, dport=8080, flags="PA", seq=sa.ack, ack=sa.seq + 1)/req)
time.sleep(2)               # let r2's segments arrive before stopping the sniffer
pk = t.stop()
for p in pk:
    print(p[TCP].flags, len(p[TCP].payload))

start = sa.seq + 1
buf = bytearray()
for p in sorted(pk, key=lambda p: p[TCP].seq):
    off = p[TCP].seq - start
    buf[off:off + len(p[TCP].payload)] = bytes(p[TCP].payload)

reply = bytes(buf)
print(reply.decode().split("\r\n")[0])
print(reply.decode().split("\r\n\r\n")[1])
