from scapy.all import *
load_contrib("isis")
pkts = rdpcap("/tmp/r1-r1-e0.pcap")
pkts
pkts.summary()
hellos = pkts.filter(lambda p: p.haslayer(ISIS_L1_LAN_Hello))
hellos
wrpcap("/tmp/hellos.pcap", hellos)
with PcapReader("/tmp/hellos.pcap") as r:
    for p in r:
        print(p.src, p[ISIS_L1_LAN_Hello].sourceid, len(p))

