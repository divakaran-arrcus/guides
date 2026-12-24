"""IS-IS PDUs for the Scapy speaker, built with scapy.contrib.isis.

The speaker is a level-1 IS on r1's LAN: system ID 0000.0000.0099, hostname
"scapy", advertising 203.0.113.99/32. Every builder returns a full 802.3
frame (Dot3 / LLC / ISIS_CommonHdr / PDU) ready for sendp().
"""
from scapy.all import Dot3, LLC
from scapy.contrib.isis import (
    ISIS_AreaEntry, ISIS_AreaTlv, ISIS_CommonHdr, ISIS_DynamicHostnameTlv,
    ISIS_ExtendedIpPrefix, ISIS_ExtendedIpReachabilityTlv, ISIS_ExtendedIsNeighbourEntry,
    ISIS_ExtendedIsReachabilityTlv, ISIS_IpInterfaceAddressTlv, ISIS_IsNeighbourTlv,
    ISIS_L1_CSNP, ISIS_L1_LAN_Hello, ISIS_L1_LSP, ISIS_L1_PSNP, ISIS_LspEntry, ISIS_LspEntryTlv,
    ISIS_ProtocolsSupportedTlv,
)

SPEAKER = {
    "sysid": "0000.0000.0099",
    "area": "49.0001",
    "hostname": "scapy",
    "prefix": "203.0.113.99/32",
    "mac": "02:00:00:00:99:00",
}
ALL_L1_IS = "01:80:c2:00:00:14"
ADDRESS = "198.51.100.100"          # s1-e0, advertised in TLV 132
OWN_LSP = SPEAKER["sysid"] + ".00-00"
NO_LAN_ID = "0000.0000.0000.00"     # what r1 sends before a DIS is elected
MAX_SEQ = 0xFFFFFFFF
LIFETIME = 1200                     # seconds; what our LSP asks others to hold it
REFRESH_EVERY = 900                 # re-originate well before LIFETIME runs out (ISO 10589 7.3.13)


class SeqExhausted(Exception):
    """The speaker's LSP sequence number can't go any higher."""


def _frame(pdu, **hdr):
    return Dot3(dst=ALL_L1_IS, src=SPEAKER["mac"]) / LLC(dsap=0xfe, ssap=0xfe, ctrl=3) / ISIS_CommonHdr(**hdr) / pdu


def _area():
    return ISIS_AreaTlv(areas=[ISIS_AreaEntry(areaid=SPEAKER["area"])])


def iih(neighbors, lan_id=None, holdtime=10, **hdr):
    """A level-1 LAN hello. neighbors: MACs heard from (TLV 6); lan_id: the DIS's LAN ID.

    circuittype is pinned to L1: ISIS_L1_LAN_Hello defaults to L2.
    """
    tlvs = [ISIS_ProtocolsSupportedTlv(nlpids=["IPv4"]), _area(), ISIS_IpInterfaceAddressTlv(addresses=[ADDRESS])]
    if neighbors:
        tlvs.append(ISIS_IsNeighbourTlv(neighbours=list(neighbors)))
    return _frame(ISIS_L1_LAN_Hello(circuittype="L1", sourceid=SPEAKER["sysid"], holdingtime=holdtime,
                                    priority=0, lanid=lan_id or NO_LAN_ID, tlvs=tlvs), **hdr)


def lsp(seq, lan_id, lifetime=LIFETIME, prefix=None, **hdr):
    """The speaker's LSP 0000.0000.0099.00-00.

    lan_id: the pseudonode it reaches (TLV 22), or None to leave TLV 22 out.
    typeblock is pinned to L1: ISIS_L1_LSP defaults to L1+L2.
    """
    tlvs = [_area(), ISIS_ProtocolsSupportedTlv(nlpids=["IPv4"]),
            ISIS_DynamicHostnameTlv(hostname=SPEAKER["hostname"]), ISIS_IpInterfaceAddressTlv(addresses=[ADDRESS])]
    if lan_id:
        tlvs.append(ISIS_ExtendedIsReachabilityTlv(neighbours=[ISIS_ExtendedIsNeighbourEntry(neighbourid=lan_id, metric=10)]))
    tlvs.append(ISIS_ExtendedIpReachabilityTlv(pfxs=[ISIS_ExtendedIpPrefix(metric=10, pfx=prefix or SPEAKER["prefix"])]))
    return _frame(ISIS_L1_LSP(lifetime=lifetime, lspid=OWN_LSP, seqnum=seq, typeblock="L1", tlvs=tlvs), **hdr)


def psnp(entries):
    """A level-1 PSNP from the speaker. entries: (lsp_id, seq, checksum, lifetime).

    On a LAN, an entry with a lower sequence number than the DIS holds (0 here)
    asks the DIS to send that LSP.
    """
    lsps = [ISIS_LspEntry(lspid=i, seqnum=s, checksum=c, lifetime=l) for i, s, c, l in entries]
    return _frame(ISIS_L1_PSNP(sourceid=SPEAKER["sysid"] + ".00", tlvs=[ISIS_LspEntryTlv(entries=lsps)]))


def lan_id_of(iih_pkt):
    return iih_pkt[ISIS_L1_LAN_Hello].lanid


def _entries(snp):
    return [e for t in snp.tlvs if isinstance(t, ISIS_LspEntryTlv) for e in t.entries]


def requested_lsps(psnp_pkt):
    return [e.lspid for e in _entries(psnp_pkt[ISIS_L1_PSNP])]


def csnp_entries(csnp_pkt):
    """(lsp_id, seq, checksum, lifetime) for every LSP a CSNP lists."""
    return [(e.lspid, e.seqnum, e.checksum, e.lifetime) for e in _entries(csnp_pkt[ISIS_L1_CSNP])]


def _lsp_key(lsp_id):
    return bytes.fromhex(lsp_id.replace(".", "").replace("-", ""))


def csnp_lacks(csnp_pkt, lsp_id):
    """True if lsp_id falls in the CSNP's range but isn't listed: the DIS doesn't have it."""
    c = csnp_pkt[ISIS_L1_CSNP]
    if not _lsp_key(c.startlspid) <= _lsp_key(lsp_id) <= _lsp_key(c.endlspid):
        return False
    return all(e.lspid != lsp_id for e in _entries(c))


def csnp_behind(csnp_pkt, lsp_id, seq):
    """True if the DIS is behind on lsp_id: the CSNP's range covers it but lists it
    with an older seq than ours, or not at all. Either way we send ours (ISO 10589 7.3.15.2)."""
    if csnp_lacks(csnp_pkt, lsp_id):
        return True
    return any(e.lspid == lsp_id and e.seqnum < seq for e in _entries(csnp_pkt[ISIS_L1_CSNP]))


def own_seq_seen(pkt, lsp_id):
    """(seq, checksum, lifetime) of lsp_id in an LSP or CSNP, or None if it isn't there."""
    if pkt.haslayer(ISIS_L1_LSP):
        l = pkt[ISIS_L1_LSP]
        return (l.seqnum, l.checksum, l.lifetime) if l.lspid == lsp_id else None
    if pkt.haslayer(ISIS_L1_CSNP):
        for e in _entries(pkt[ISIS_L1_CSNP]):
            if e.lspid == lsp_id:
                return (e.seqnum, e.checksum, e.lifetime)
    return None


def should_bump(own_seq, own_cksum, seen):
    """The own-LSP rule: the new sequence number, or None for no change.

    Bump only when the network holds a copy of our LSP that is newer (a higher
    seq) or that differs from ours at the same seq (a different checksum),
    or that is a purge (lifetime 0) of the seq we hold: ISO 10589 7.3.16.4
    has the originator reissue it with a higher seq. The in-sync case, which
    every periodic CSNP shows, changes nothing.
    """
    if seen is None:
        return None
    seq, cksum, lifetime = seen
    if seq < own_seq or (seq == own_seq and cksum == own_cksum and lifetime > 0):
        return None
    return next_seq(seq)


def next_seq(seq):
    """seq + 1, or SeqExhausted when seq is already the last one (0xFFFFFFFF)."""
    if seq >= MAX_SEQ:
        raise SeqExhausted(f"seq {seq:#x}")
    return seq + 1
