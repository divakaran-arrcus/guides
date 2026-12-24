"""The same level-1 speaker as loop.py, as a Scapy Automaton.

    python -m speaker.automaton --iface s1-e0 --duration 60 [--no-flood]

States DOWN -> INIT -> UP, and END when --duration runs out. It prints the
same lines as loop.py (state, lsp seq, psnp req, summary), and has the same
scope: one other router on the LAN, one PSNP request from the first CSNP.
"""
import argparse
import json
import time

from scapy.all import ATMT, Automaton, Dot3, conf, raw
from scapy.contrib.isis import ISIS_IsNeighbourTlv, ISIS_L1_CSNP, ISIS_L1_LAN_Hello, ISIS_L1_LSP, ISIS_L1_PSNP

from speaker.isis_pdus import (NO_LAN_ID, OWN_LSP, REFRESH_EVERY, SPEAKER, SeqExhausted, csnp_behind, csnp_entries,
                               iih, lsp, next_seq, own_seq_seen, psnp, requested_lsps, should_bump)

HELLO_EVERY = 3
HOLDTIME = 10
BPF = "ether dst 01:80:c2:00:00:14 and not ether src %s" % SPEAKER["mac"]


def say(*words):
    print(*words, flush=True)


class IsisSpeaker(Automaton):
    def __init__(self, *args, **kargs):
        # Automaton.__init__ picks the send socket class from `ll`, default L3socket (IP).
        # IS-IS rides directly on 802.3, so it needs an L2 socket.
        kargs.setdefault("ll", conf.L2socket)
        super().__init__(*args, **kargs)

    def parse_args(self, iface, duration, flood=True, **kargs):
        self.setup(iface, duration, flood)
        # These kargs become the socket arguments: both sockets bind to iface and
        # take the BPF filter, so the automaton never sees its own frames.
        super().parse_args(iface=iface, filter=BPF, **kargs)

    def setup(self, iface, duration, flood):
        self.iface, self.flood = iface, flood
        self.end = time.monotonic() + duration
        self.status = dict(neighbor_mac=None, lan_id=None, state=None, lsp_seq=0, lsps_sent=0)
        self.hold_until = 0.0
        self.own_cksum = self.own_lan_id = None
        self.own_at = 0.0
        self.seen_seq = 0
        self.asked = False
        self.exhausted = False
        self.where = "DOWN"      # the state we are in (Automaton's self.state exists only while it runs)

    # ---- helpers -------------------------------------------------------
    def enter(self, name):
        self.where = name.upper()
        if self.exhausted:
            return                           # frozen, as in loop.py: the state line stays SeqExhausted
        if self.status["state"] != name:
            self.status["state"] = name
            say("state", name)

    def hello(self):
        nbr = self.status["neighbor_mac"]
        self.send(iih([nbr] if nbr else [], lan_id=self.status["lan_id"], holdtime=HOLDTIME))

    def originate(self, seq):
        b = raw(lsp(seq, self.status["lan_id"]))
        self.own_cksum = Dot3(b)[ISIS_L1_LSP].checksum
        self.own_lan_id = self.status["lan_id"]
        self.own_at = time.monotonic()
        self.status["lsp_seq"] = seq
        self.status["lsps_sent"] += 1
        self.send(Dot3(b))
        say("lsp seq", seq)

    def exhaust(self):
        say("seq exhausted")
        self.status["state"] = "SeqExhausted"
        say("state SeqExhausted")
        self.exhausted = True

    def maybe_originate(self):
        """Originate when the LAN ID is new to us, or when our LSP is due a refresh."""
        lan = self.status["lan_id"]
        if (self.flood and not self.exhausted and lan not in (None, NO_LAN_ID)
                and (self.own_lan_id != lan or time.monotonic() - self.own_at >= REFRESH_EVERY)):
            try:
                self.originate(next_seq(max(self.status["lsp_seq"], self.seen_seq)))
            except SeqExhausted:
                self.exhaust()

    def resend(self):
        self.send(lsp(self.status["lsp_seq"], self.own_lan_id))
        self.status["lsps_sent"] += 1

    def check_own(self, pkt):
        seen = own_seq_seen(pkt, OWN_LSP)
        if seen is None or not self.flood or self.exhausted:   # exhausted: frozen
            return
        if self.status["lsp_seq"] == 0:
            self.seen_seq = max(self.seen_seq, seen[0])
            return
        try:
            new = should_bump(self.status["lsp_seq"], self.own_cksum, seen)
        except SeqExhausted:
            self.exhaust()
            return
        if new is not None:
            self.originate(new)

    def step(self, pkt):
        """Handle one received frame. Raise the next state only when it changes."""
        st = self.status
        if pkt.haslayer(ISIS_L1_LAN_Hello):
            h = pkt[ISIS_L1_LAN_Hello]
            st["neighbor_mac"], st["lan_id"] = pkt.src, h.lanid
            self.hold_until = time.monotonic() + h.holdingtime
            heard = [m for t in h.tlvs if isinstance(t, ISIS_IsNeighbourTlv) for m in t.neighbours]
            want = "UP" if SPEAKER["mac"] in heard else "INIT"
            if self.exhausted:
                want = self.where                # frozen, as in loop.py
            if want != self.where:
                raise getattr(self, want)()
            if want == "UP":
                self.maybe_originate()       # the LAN ID may have changed
            return
        if self.where != "UP":
            return                           # no adjacency: only hellos matter
        flooding = self.flood and not self.exhausted and st["lsp_seq"]
        if pkt.haslayer(ISIS_L1_CSNP):
            if not self.asked:
                want = [(i, 0, 0, life) for i, _, _, life in csnp_entries(pkt) if i != OWN_LSP]
                if want:
                    self.send(psnp(want))
                    say("psnp req", len(want))
                self.asked = True
            self.check_own(pkt)
            if flooding and csnp_behind(pkt, OWN_LSP, st["lsp_seq"]):
                self.resend()
        elif pkt.haslayer(ISIS_L1_PSNP):
            if flooding and OWN_LSP in requested_lsps(pkt):
                self.resend()
        elif pkt.haslayer(ISIS_L1_LSP):
            self.check_own(pkt)

    def tick(self):
        """Every HELLO_EVERY seconds, in every state: end, hold timer, hello."""
        if time.monotonic() >= self.end:
            raise self.END()
        if not self.exhausted and self.where != "DOWN" and time.monotonic() > self.hold_until:
            self.status.update(neighbor_mac=None, lan_id=None)
            raise self.DOWN()
        self.hello()
        if self.where == "UP":
            self.maybe_originate()           # the periodic refresh

    # ---- states --------------------------------------------------------
    @ATMT.state(initial=1)
    def DOWN(self):
        self.asked = False
        self.enter("Down")
        self.hello()

    @ATMT.state()
    def INIT(self):
        self.asked = False
        self.enter("Init")
        self.hello()                         # list r1 right away

    @ATMT.state()
    def UP(self):
        self.enter("Up")
        self.maybe_originate()

    @ATMT.state(final=1)
    def END(self):
        return dict(self.status)

    # ---- one receive condition and one hello timer per live state ------
    @ATMT.receive_condition(DOWN)
    def rx_down(self, pkt):
        self.step(pkt)

    @ATMT.receive_condition(INIT)
    def rx_init(self, pkt):
        self.step(pkt)

    @ATMT.receive_condition(UP)
    def rx_up(self, pkt):
        self.step(pkt)

    @ATMT.timer(DOWN, HELLO_EVERY)
    def tick_down(self):
        self.tick()

    @ATMT.timer(INIT, HELLO_EVERY)
    def tick_init(self):
        self.tick()

    @ATMT.timer(UP, HELLO_EVERY)
    def tick_up(self):
        self.tick()


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--iface", default="s1-e0")
    ap.add_argument("--duration", type=float, default=60)
    ap.add_argument("--no-flood", action="store_true")
    a = ap.parse_args()
    result = IsisSpeaker(iface=a.iface, duration=a.duration, flood=not a.no_flood).run()
    say("summary", json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
