from scapy.all import *
import time
load_contrib("isis")
from speaker.isis_pdus import iih
hello = iih([])
hello.summary()
[type(t).__name__ for t in hello[ISIS_L1_LAN_Hello].tlvs]
for i in range(4):
    sendp(hello, iface="s1-e0", verbose=False)
    time.sleep(3)

