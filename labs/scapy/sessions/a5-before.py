from scapy.all import *
load_contrib("isis")
pk = rdpcap("/tmp/r1-r1-e1.pcap")
purge = next(p for p in pk if p.haslayer(ISIS_L1_LSP) and p[ISIS_L1_LSP].lifetime == 0)
purge[ISIS_L1_LSP].lspid
[type(t).__name__ for t in purge[ISIS_L1_LSP].tlvs]
purge[ISIS_GenericTlv].show()
