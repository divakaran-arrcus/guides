"""A level-1 IS-IS speaker as one plain loop: hellos, adjacency, one LSP.

    python -m speaker.loop --iface s1-e0 --duration 60 [--no-flood]

Output, one line each (other tools wait on these exact forms):
    state <Down|Init|Up|SeqExhausted>   on every state change
    lsp seq <n>                          each time the LSP is originated
    psnp req <n>                         when it asks the DIS for LSPs
    summary <json>                       at the end
"""
import argparse
import json
import queue
import threading
import time

from scapy.all import AsyncSniffer, raw, sendp, Dot3
from scapy.contrib.isis import ISIS_IsNeighbourTlv, ISIS_L1_CSNP, ISIS_L1_LAN_Hello, ISIS_L1_LSP, ISIS_L1_PSNP

from speaker.isis_pdus import (NO_LAN_ID, OWN_LSP, SPEAKER, SeqExhausted, csnp_entries, csnp_lacks, iih, lsp,
                               own_seq_seen, psnp, requested_lsps, should_bump)

HELLO_EVERY = 3     # seconds
HOLDTIME = 10       # what our hellos ask r1 to wait
BPF = "ether dst 01:80:c2:00:00:14 and not ether src %s" % SPEAKER["mac"]


def say(*words):
    print(*words, flush=True)


def run(iface, duration, flood=True, stop=None, status=None):
    st = status if status is not None else {}
    st.update(neighbor_mac=None, lan_id=None, state="Down", lsp_seq=0, lsps_sent=0)
    stop = stop or threading.Event()
    say("state Down")
    rx = queue.Queue()
    armed = threading.Event()
    sniffer = AsyncSniffer(iface=iface, filter=BPF, prn=rx.put, store=False, started_callback=armed.set)
    sniffer.start()
    if not armed.wait(10):
        raise RuntimeError("sniffer did not start")

    own = {"cksum": None, "lan_id": None, "seen": 0}  # what we flooded, and the highest seq seen for us
    hold_until = 0.0        # when r1's hellos expire
    asked = False           # PSNP request sent after this Up
    exhausted = False

    def set_state(new):
        if st["state"] != new:
            st["state"] = new
            say("state", new)

    def originate(seq):
        f = lsp(seq, st["lan_id"])
        b = raw(f)
        own["cksum"] = Dot3(b)[ISIS_L1_LSP].checksum
        own["lan_id"] = st["lan_id"]
        st["lsp_seq"] = seq
        st["lsps_sent"] += 1
        sendp(b, iface=iface, verbose=False)
        say("lsp seq", seq)

    def resend():
        sendp(lsp(st["lsp_seq"], own["lan_id"]), iface=iface, verbose=False)
        st["lsps_sent"] += 1

    def check_own(pkt):
        nonlocal exhausted
        seen = own_seq_seen(pkt, OWN_LSP)
        if seen is None or not flood:
            return
        if st["lsp_seq"] == 0:              # not originated yet: start above any stale copy
            own["seen"] = max(own["seen"], seen[0])
            return
        try:
            new = should_bump(st["lsp_seq"], own["cksum"], seen)
        except SeqExhausted:
            say("seq exhausted")
            exhausted = True
            set_state("SeqExhausted")
            return
        if new is not None:
            originate(new)

    end = time.monotonic() + duration
    next_hello = 0.0
    try:
        while time.monotonic() < end and not stop.is_set():
            now = time.monotonic()
            if now >= next_hello:
                nbrs = [st["neighbor_mac"]] if st["neighbor_mac"] else []
                sendp(iih(nbrs, lan_id=st["lan_id"], holdtime=HOLDTIME), iface=iface, verbose=False)
                next_hello = now + HELLO_EVERY
            if st["state"] in ("Init", "Up") and now > hold_until:
                st.update(neighbor_mac=None, lan_id=None)
                asked = False
                set_state("Down")
            # Originate once Up and the DIS has a LAN ID; again if the LAN ID changes.
            if (flood and not exhausted and st["state"] == "Up" and st["lan_id"] not in (None, NO_LAN_ID)
                    and own["lan_id"] != st["lan_id"]):
                originate(max(st["lsp_seq"], own["seen"]) + 1)
            try:
                pkt = rx.get(timeout=0.2)
            except queue.Empty:
                continue

            if pkt.haslayer(ISIS_L1_LAN_Hello):
                h = pkt[ISIS_L1_LAN_Hello]
                st["neighbor_mac"] = pkt.src
                st["lan_id"] = h.lanid
                hold_until = time.monotonic() + h.holdingtime
                heard = [m for t in h.tlvs if isinstance(t, ISIS_IsNeighbourTlv) for m in t.neighbours]
                if not exhausted:
                    if SPEAKER["mac"] in heard:
                        set_state("Up")
                    else:
                        asked = False
                        set_state("Init")
            elif st["state"] not in ("Up", "SeqExhausted"):
                continue                     # no adjacency: ignore everything but hellos
            elif pkt.haslayer(ISIS_L1_CSNP):
                if not asked:
                    want = [(i, 0, 0, life) for i, _, _, life in csnp_entries(pkt) if i != OWN_LSP]
                    if want:
                        sendp(psnp(want), iface=iface, verbose=False)
                        say("psnp req", len(want))
                    asked = True
                check_own(pkt)
                if flood and not exhausted and st["lsp_seq"] and csnp_lacks(pkt, OWN_LSP):
                    resend()
            elif pkt.haslayer(ISIS_L1_PSNP):
                if flood and not exhausted and st["lsp_seq"] and OWN_LSP in requested_lsps(pkt):
                    resend()
            elif pkt.haslayer(ISIS_L1_LSP):
                check_own(pkt)
    finally:
        sniffer.stop()
    return dict(st)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--iface", default="s1-e0")
    ap.add_argument("--duration", type=float, default=60)
    ap.add_argument("--no-flood", action="store_true", help="hellos only: never originate scapy.00-00")
    a = ap.parse_args()
    result = run(a.iface, a.duration, flood=not a.no_flood)
    say("summary", json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
