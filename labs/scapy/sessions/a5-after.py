from scapy.all import *
load_contrib("isis")
from speaker import poi_tlv
poi_tlv.register()
pk = rdpcap("/tmp/r1-r1-e1.pcap")
purge = next(p for p in pk if p.haslayer(ISIS_L1_LSP) and p[ISIS_L1_LSP].lifetime == 0)
[type(t).__name__ for t in purge[ISIS_L1_LSP].tlvs]
purge[poi_tlv.ISIS_PurgeOriginatorTlv].show()
raw(poi_tlv.ISIS_PurgeOriginatorTlv(sysids=["0000.0000.0001"])).hex()
