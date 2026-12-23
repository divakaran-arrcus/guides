from scapy.all import *
load_contrib("isis")
from collections import Counter
pk = rdpcap("/tmp/r1-r1-e0.pcap")
pk.summary()
hello = next(p for p in pk if p.haslayer(ISIS_L1_LAN_Hello) and p.src == "02:00:00:00:01:00")
len(hello)
h = hello[ISIS_L1_LAN_Hello].copy()
Counter(type(t).__name__ for t in h.tlvs)
h.tlvs = [t for t in h.tlvs if not isinstance(t, ISIS_PaddingTlv)]
h.show()
pseudonode = lambda l: l.lspid.startswith("0000.0000.0001.") and not l.lspid.endswith(".00-00")
lsp = next(p for p in pk if p.haslayer(ISIS_L1_LSP) and pseudonode(p[ISIS_L1_LSP]))
lsp[ISIS_L1_LSP].show()
csnp = next(p for p in pk if p.haslayer(ISIS_L1_CSNP))
csnp[ISIS_L1_CSNP].show()
