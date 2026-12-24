"""TLV 13, Purge Originator Identification (RFC 6232), as a Scapy layer.

contrib.isis names TLV 13 but has no class for it, so it dissects as
ISIS_GenericTlv (type, len, raw val). register() teaches the dissector:

    from speaker import poi_tlv; poi_tlv.register()
"""
import scapy.contrib.isis as isis
from scapy.fields import ByteEnumField, ConditionalField, FieldLenField, FieldListField, StrLenField


class ISIS_PurgeOriginatorTlv(isis.ISIS_GenericTlv):
    name = "ISIS Purge Originator Identification TLV"
    fields_desc = [
        ByteEnumField("type", 13, isis._isis_tlv_names),
        # len covers the count byte plus 6 bytes per system ID.
        FieldLenField("len", None, length_of="sysids", fmt="B", adjust=lambda pkt, x: x + 1 + len(pkt.rest)),
        # Everything below is bounded by len, never by count, so a malformed TLV 13
        # (count that lies, len 0, len not 1 + 6n) stays inside its own bytes and
        # the TLVs after it still dissect.
        ConditionalField(FieldLenField("count", None, count_of="sysids", fmt="B"),
                         lambda pkt: pkt.len is None or pkt.len >= 1),
        FieldListField("sysids", [], isis.ISIS_SystemIdField("", "0000.0000.0000"),
                       length_from=lambda pkt: _body(pkt) // 6 * 6),
        StrLenField("rest", b"", length_from=lambda pkt: _body(pkt) % 6),   # leftover bytes, if any
    ]


def _body(pkt):
    """Bytes after the count byte."""
    return max(0, (pkt.len or 0) - 1)


def register():
    """Bind TLV 13 to ISIS_PurgeOriginatorTlv in contrib.isis's TLV dispatch.

    The dispatcher maps a TLV number to a class *name* and looks the name up in
    contrib.isis's own module globals, so the class has to live there too.
    """
    isis.ISIS_PurgeOriginatorTlv = ISIS_PurgeOriginatorTlv
    isis._isis_tlv_classes[13] = "ISIS_PurgeOriginatorTlv"
