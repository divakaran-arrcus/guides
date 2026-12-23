"""Offline tests for speaker.isis_pdus: build PDUs, dissect them, check fields. No network."""
import pytest
from scapy.all import Dot3, LLC, raw
from scapy.contrib.isis import (ISIS_CommonHdr, ISIS_L1_LAN_Hello, ISIS_L1_LSP, ISIS_L1_CSNP,
                                ISIS_LspEntryTlv, ISIS_LspEntry, ISIS_AreaTlv, ISIS_IsNeighbourTlv,
                                ISIS_ExtendedIpReachabilityTlv, ISIS_ExtendedIsReachabilityTlv,
                                ISIS_DynamicHostnameTlv)

from speaker.isis_pdus import (ALL_L1_IS, SPEAKER, SeqExhausted, csnp_behind, csnp_lacks, iih, lan_id_of, lsp,
                               next_seq, own_seq_seen, psnp, requested_lsps, should_bump)

R1_MAC = "02:00:00:00:01:00"
LAN = "0000.0000.0001.10"
OWN = "0000.0000.0099.00-00"


def tlv(pkt, cls):
    return next(t for t in pkt.tlvs if isinstance(t, cls))


def redissect(p):
    return Dot3(raw(p))


def csnp(entries):
    return (Dot3(dst=ALL_L1_IS, src=R1_MAC) / LLC(dsap=0xfe, ssap=0xfe, ctrl=3) / ISIS_CommonHdr() /
            ISIS_L1_CSNP(sourceid="0000.0000.0001.00",
                         tlvs=[ISIS_LspEntryTlv(entries=[ISIS_LspEntry(lspid=i, seqnum=s, checksum=c, lifetime=1100)
                                                          for i, s, c in entries])]))


def test_iih_frame():
    p = redissect(iih([]))
    assert p[Dot3].dst == ALL_L1_IS
    assert p[Dot3].src == SPEAKER["mac"]
    assert (p[LLC].dsap, p[LLC].ssap, p[LLC].ctrl) == (0xfe, 0xfe, 3)
    assert p[ISIS_CommonHdr].pdutype == 15
    h = p[ISIS_L1_LAN_Hello]
    assert h.circuittype == 1
    assert h.priority == 0
    assert h.sourceid == SPEAKER["sysid"]
    assert [a.areaid for a in tlv(h, ISIS_AreaTlv).areas] == ["49.0001"]


def test_iih_lists_neighbor():
    h = redissect(iih([R1_MAC], lan_id=LAN))[ISIS_L1_LAN_Hello]
    assert tlv(h, ISIS_IsNeighbourTlv).neighbours == [R1_MAC]
    assert h.lanid == LAN
    assert lan_id_of(redissect(iih([], lan_id=LAN))) == LAN


def test_lsp_checksum_and_length():
    b = raw(lsp(1, LAN))
    p = Dot3(b)
    l = p[ISIS_L1_LSP]
    assert l.pdulength == len(raw(p[ISIS_CommonHdr]))
    assert l.checksum != 0
    again = p.copy()
    again[ISIS_L1_LSP].checksum = None
    again[ISIS_L1_LSP].pdulength = None
    # Setting a field on an inner layer of a dissected packet leaves the outer layers' cached
    # bytes in place, and a layer that builds from its cache skips its post_build. The skipped
    # one is ISIS_CommonHdr's, which computes the LSP checksum, so the checksum goes out as
    # 0x0000. clear_cache() on the whole packet makes every layer build from its fields again.
    again.clear_cache()
    assert raw(again) == b


def test_lsp_reachability():
    l = redissect(lsp(3, LAN))[ISIS_L1_LSP]
    assert l.lspid == OWN and l.seqnum == 3
    assert l.typeblock == 0x01
    assert [p.pfx for p in tlv(l, ISIS_ExtendedIpReachabilityTlv).pfxs] == ["203.0.113.99/32"]
    assert [n.neighbourid for n in tlv(l, ISIS_ExtendedIsReachabilityTlv).neighbours] == [LAN]
    assert tlv(l, ISIS_DynamicHostnameTlv).hostname == b"scapy"


def test_lsp_without_pseudonode():
    l = redissect(lsp(1, None))[ISIS_L1_LSP]
    assert not any(isinstance(t, ISIS_ExtendedIsReachabilityTlv) for t in l.tlvs)


def test_psnp_and_csnp_helpers():
    req = redissect(psnp([("0000.0000.0001.00-00", 0, 0, 1100), ("0000.0000.0002.00-00", 0, 0, 1100)]))
    assert req[ISIS_CommonHdr].pdutype == 26
    assert requested_lsps(req) == ["0000.0000.0001.00-00", "0000.0000.0002.00-00"]
    c = redissect(csnp([("0000.0000.0001.00-00", 9, 0x1111)]))
    assert csnp_lacks(c, OWN) is True
    c = redissect(csnp([("0000.0000.0001.00-00", 9, 0x1111), (OWN, 2, 0x2222)]))
    assert csnp_lacks(c, OWN) is False


def test_own_seq_seen():
    assert own_seq_seen(redissect(csnp([(OWN, 7, 0x1234)])), OWN) == (7, 0x1234, 1100)
    assert own_seq_seen(redissect(csnp([("0000.0000.0001.00-00", 7, 0x1234)])), OWN) is None
    l = redissect(lsp(4, LAN))
    assert own_seq_seen(l, OWN) == (4, l[ISIS_L1_LSP].checksum, 1200)


@pytest.mark.parametrize("seen, want", [
    ((5, 0xaaaa, 1100), None),     # in sync: no churn
    ((4, 0x0001, 1100), None),     # older: ignore
    ((4, 0x0001, 0), None),        # purge of an older seq: ignore
    (None, None),
    ((9, 0x0001, 1100), 10),       # newer: outrank it
    ((5, 0xbbbb, 1100), 6),        # same seq, different content
    ((5, 0xaaaa, 0), 6),           # purge of our current LSP: reissue (ISO 10589 7.3.16.4)
])
def test_should_bump(seen, want):
    assert should_bump(5, 0xaaaa, seen) == want


def test_should_bump_exhausted():
    with pytest.raises(SeqExhausted):
        should_bump(5, 0xaaaa, (0xFFFFFFFF, 0x0001, 1100))


def test_next_seq_guard():
    assert next_seq(1) == 2
    with pytest.raises(SeqExhausted):
        next_seq(0xFFFFFFFF)


def test_csnp_behind():
    c = redissect(csnp([("0000.0000.0001.00-00", 9, 0x1111), (OWN, 1, 0x2222)]))
    assert csnp_behind(c, OWN, 2) is True          # DIS holds seq 1, we have 2
    assert csnp_behind(c, OWN, 1) is False         # in sync
    assert csnp_behind(redissect(csnp([("0000.0000.0001.00-00", 9, 0x1111)])), OWN, 1) is True
