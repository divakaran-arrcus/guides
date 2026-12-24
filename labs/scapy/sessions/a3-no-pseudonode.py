from scapy.all import *
import time
load_contrib("isis")
from speaker.isis_pdus import lsp
bare = lsp(1, None)
[type(t).__name__ for t in bare[ISIS_L1_LSP].tlvs]
sendp(bare, iface="s1-e0")
time.sleep(3)               # give r1 and r2 time to install the prefix
