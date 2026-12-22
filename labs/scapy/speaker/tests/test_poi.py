"""The custom TLV 13 layer (RFC 6232 Purge Originator Identification)."""
import pytest
import scapy.contrib.isis as isis
from scapy.all import raw

from speaker import poi_tlv

ONE_ID = bytes.fromhex("0d07" "01" "000000000001")
TWO_IDS = bytes.fromhex("0d0d" "02" "000000000001" "000000000002")


@pytest.fixture
def table(monkeypatch):
    """Each test gets its own copy of contrib.isis's TLV table, so register() doesn't leak between tests."""
    monkeypatch.setattr(isis, "_isis_tlv_classes", dict(isis._isis_tlv_classes))
    return isis._isis_tlv_classes


def test_poi_unregistered_is_generic(table):
    t = isis._ISIS_GuessTlvClass(ONE_ID)
    assert type(t) is isis.ISIS_GenericTlv
    assert (t.type, t.len, t.val) == (13, 7, ONE_ID[2:])


def test_poi_roundtrip(table):
    poi_tlv.register()
    t = isis._ISIS_GuessTlvClass(ONE_ID)
    assert type(t) is poi_tlv.ISIS_PurgeOriginatorTlv
    assert (t.type, t.len, t.count, t.sysids) == (13, 7, 1, ["0000.0000.0001"])
    assert raw(t) == ONE_ID
    two = isis._ISIS_GuessTlvClass(TWO_IDS)
    assert two.sysids == ["0000.0000.0001", "0000.0000.0002"]
    assert raw(two) == TWO_IDS


def test_poi_build_computes_lengths(table):
    t = poi_tlv.ISIS_PurgeOriginatorTlv(sysids=["0000.0000.0001", "0000.0000.0002"])
    assert raw(t) == TWO_IDS


def test_poi_register_is_idempotent(table):
    poi_tlv.register()
    poi_tlv.register()
    assert table[13] == "ISIS_PurgeOriginatorTlv"


def test_poi_lying_count_stays_inside_its_tlv(table):
    """count says 2, len says one ID: the next TLV (an area TLV) must survive."""
    poi_tlv.register()
    lying = bytes.fromhex("0d07" "02" "000000000001")
    area = bytes(isis.ISIS_AreaTlv(areas=[isis.ISIS_AreaEntry(areaid="49.0001")]))
    first = isis._ISIS_GuessTlvClass(lying + area)
    assert first.sysids == ["0000.0000.0001"]
    assert first.count == 2
    assert isinstance(first.payload, isis.conf.padding_layer)
    assert bytes(first.payload) == area


@pytest.mark.parametrize("body", ["0d00", "0d04" "01" "000000", "0d08" "01" "000000000001" "ab"])
def test_poi_malformed_len_keeps_next_tlv(table, body):
    """len 0, or len that isn't 1 + 6n: the TLV keeps only its own bytes."""
    poi_tlv.register()
    area = bytes(isis.ISIS_AreaTlv(areas=[isis.ISIS_AreaEntry(areaid="49.0001")]))
    first = isis._ISIS_GuessTlvClass(bytes.fromhex(body) + area)
    assert type(first) is poi_tlv.ISIS_PurgeOriginatorTlv
    assert bytes(first.payload) == area
    assert raw(first) == bytes.fromhex(body) + area
