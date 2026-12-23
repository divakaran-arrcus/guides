"""A level-1 IS-IS speaker as one plain loop: hellos, adjacency, one LSP.

    python -m speaker.loop --iface s1-e0 --duration 60 [--no-flood]

Output, one line each (other tools wait on these exact forms):
    state <Down|Init|Up|SeqExhausted>   on every state change
    lsp seq <n>                          each time the LSP is originated
    psnp req <n>                         when it asks the DIS for LSPs
    summary <json>                       at the end

Scope, on purpose: one other router on the LAN (r1). The speaker keeps a
single neighbor, the sender of the last hello; with a second IS on the LAN
its state would follow whichever spoke last. It asks for LSPs once, from the
first CSNP's range, which covers r1's whole LSDB here (a big LSDB splits its
CSNPs into ranges, and a real IS requests per range).
"""
import argparse
import json
import queue
import threading
import time

from scapy.all import AsyncSniffer, raw, sendp, Dot3
from scapy.contrib.isis import ISIS_IsNeighbourTlv, ISIS_L1_CSNP, ISIS_L1_LAN_Hello, ISIS_L1_LSP, ISIS_L1_PSNP

from speaker.isis_pdus import (NO_LAN_ID, OWN_LSP, REFRESH_EVERY, SPEAKER, SeqExhausted, csnp_behind, csnp_entries,
                               iih, lsp, next_seq, own_seq_seen, psnp, requested_lsps, should_bump)

HELLO_EVERY = 3     # seconds
HOLDTIME = 10       # what our hellos ask r1 to wait
BPF = "ether dst 01:80:c2:00:00:14 and not ether src %s" % SPEAKER["mac"]
OPEN_WAIT = 10      # seconds to wait for the sniffer's socket to open


def sniffing(s):
    """True while the AsyncSniffer's thread is capturing. Scapy 2.8.0 leaves running
    True if the capture thread died by an exception, so check the thread as well."""
    return s.running and s.thread is not None and s.thread.is_alive()


def say(*words):
    print(*words, flush=True)


def run(iface, duration, flood=True, stop=None, status=None, prefix=None):
    """Run the speaker for `duration` seconds (or until `stop` is set). `prefix`
    overrides the advertised prefix (default SPEAKER["prefix"])."""
    st = status if status is not None else {}
    st.update(neighbor_mac=None, lan_id=None, state="Down", lsp_seq=0, lsps_sent=0)
    stop = stop or threading.Event()
    say("state Down")
    rx = queue.Queue()
    armed = threading.Event()
    abandoned = threading.Event()

    def opened():
        armed.set()
        if abandoned.is_set():          # opened after run() gave up: end the capture at once
            sniffer.stop_cb()

    sniffer = AsyncSniffer(iface=iface, filter=BPF, prn=rx.put, store=False, started_callback=opened)
    sniffer.start()
    if not armed.wait(OPEN_WAIT):
        # Whichever of the two threads sees the other's flag ends the capture: a socket that
        # opens later stops itself in opened(), one that opened just now is stopped here.
        abandoned.set()
        if armed.is_set():
            sniffer.stop_cb()
        raise RuntimeError(f"sniffer did not start: {sniffer.exception!r}")

    own = {"cksum": None, "lan_id": None, "seen": 0, "at": 0.0}  # what we flooded, when, and the highest seq seen
    hold_until = 0.0        # when r1's hellos expire
    asked = False           # PSNP request sent after this Up
    exhausted = False

    def set_state(new):
        if st["state"] != new:
            st["state"] = new
            say("state", new)

    def exhaust():
        nonlocal exhausted
        say("seq exhausted")
        exhausted = True
        set_state("SeqExhausted")

    def originate(seq):
        f = lsp(seq, st["lan_id"], prefix=prefix)
        own["at"] = time.monotonic()
        b = raw(f)
        own["cksum"] = Dot3(b)[ISIS_L1_LSP].checksum
        own["lan_id"] = st["lan_id"]
        st["lsp_seq"] = seq
        st["lsps_sent"] += 1
        sendp(b, iface=iface, verbose=False)
        say("lsp seq", seq)

    def resend():
        sendp(lsp(st["lsp_seq"], own["lan_id"], prefix=prefix), iface=iface, verbose=False)
        st["lsps_sent"] += 1

    def originate_next():
        """Originate with the next seq: above our own and above any stale copy seen."""
        try:
            originate(next_seq(max(st["lsp_seq"], own["seen"])))
        except SeqExhausted:
            exhaust()

    def check_own(pkt):
        seen = own_seq_seen(pkt, OWN_LSP)
        if seen is None or not flood or exhausted:   # exhausted: frozen, nothing more to say
            return
        if st["lsp_seq"] == 0:              # not originated yet: start above any stale copy
            own["seen"] = max(own["seen"], seen[0])
            return
        try:
            new = should_bump(st["lsp_seq"], own["cksum"], seen)
        except SeqExhausted:
            exhaust()
            return
        if new is not None:
            originate(new)

    end = time.monotonic() + duration
    next_hello = 0.0
    try:
        while time.monotonic() < end and not stop.is_set():
            if not sniffing(sniffer):           # the interface went away: hellos alone would lie
                raise RuntimeError(f"sniffer stopped: {sniffer.exception!r}")
            now = time.monotonic()
            if now >= next_hello:
                nbrs = [st["neighbor_mac"]] if st["neighbor_mac"] else []
                sendp(iih(nbrs, lan_id=st["lan_id"], holdtime=HOLDTIME), iface=iface, verbose=False)
                next_hello = now + HELLO_EVERY
            if st["state"] in ("Init", "Up") and now > hold_until:
                st.update(neighbor_mac=None, lan_id=None)
                asked = False
                set_state("Down")
            # Originate once Up and the DIS has a LAN ID; again if the LAN ID changes,
            # and every REFRESH_EVERY seconds so the LSP never ages out.
            if (flood and not exhausted and st["state"] == "Up" and st["lan_id"] not in (None, NO_LAN_ID)
                    and (own["lan_id"] != st["lan_id"] or now - own["at"] >= REFRESH_EVERY)):
                originate_next()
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
                        if st["state"] != "Init":
                            next_hello = 0.0     # list r1 at once instead of up to 3 s later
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
                if flood and not exhausted and st["lsp_seq"] and csnp_behind(pkt, OWN_LSP, st["lsp_seq"]):
                    resend()
            elif pkt.haslayer(ISIS_L1_PSNP):
                if flood and not exhausted and st["lsp_seq"] and OWN_LSP in requested_lsps(pkt):
                    resend()
            elif pkt.haslayer(ISIS_L1_LSP):
                check_own(pkt)
    finally:
        if sniffing(sniffer):                   # stop() on a dead sniffer raises "Not running"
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
