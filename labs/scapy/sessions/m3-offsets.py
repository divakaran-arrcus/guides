from scapy.all import *
p = Ether(src="02:00:00:00:99:00", dst="02:00:00:00:01:00")/IP(src="198.51.100.100", dst="203.0.113.2", id=1)/TCP(sport=40000, dport=8080, seq=1000, flags="S")/Raw(b"hello")
off = 0
layer = p
while layer:
    n = len(raw(layer)) - len(raw(layer.payload))
    print(type(layer).__name__, off, n)
    off += n
    layer = layer.payload

