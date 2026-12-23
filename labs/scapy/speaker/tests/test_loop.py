"""loop.run offline: a fake AsyncSniffer feeds it frames, and sendp is recorded instead of sent."""
import threading

import pytest

from speaker import loop
from speaker.tests.test_automaton import R1_MAC, r1_hello


class FakeSniffer:
    """Stands in for AsyncSniffer: start() opens at once and hands loop.run the scripted frames.
    dies=True ends the capture right after start, the way a downed interface does."""

    def __init__(self, frames, dies=False, **kw):
        self.prn, self.started_callback = kw["prn"], kw["started_callback"]
        self.frames, self.dies = frames, dies
        self.running, self.exception, self.stops = False, None, 0
        self.thread = threading.Thread(target=lambda: None)

    def start(self):
        self.thread.start()
        self.running = True
        self.started_callback()
        for f in self.frames:
            self.prn(f)
        if self.dies:
            self.running, self.exception = False, OSError("interface down")

    def stop(self):
        if not self.running:
            raise RuntimeError("Not running ! (check .running attr)")   # what Scapy 2.8.0 raises
        self.running = False
        self.stops += 1


@pytest.fixture
def wire(monkeypatch):
    """Patch loop's sniffer and sendp. Returns (sent frames, the sniffers created)."""
    sent, made = [], []

    def sniffer(frames, dies=False):
        def make(**kw):
            s = FakeSniffer(frames, dies, **kw)
            made.append(s)
            return s
        monkeypatch.setattr(loop, "AsyncSniffer", make)

    monkeypatch.setattr(loop, "sendp", lambda pkt, **kw: sent.append(pkt))
    return sent, made, sniffer


def test_run_goes_up_and_stops_its_sniffer(wire):
    sent, made, sniffer = wire
    sniffer([r1_hello(False), r1_hello(True)])
    result = loop.run("s1-e0", 1.0, flood=False)
    assert result["state"] == "Up"
    assert result["neighbor_mac"] == R1_MAC
    assert result["lsp_seq"] == 0                   # --no-flood: never originates
    assert sent, "no hello sent"
    assert made[0].stops == 1 and not made[0].running


def test_run_raises_when_the_sniffer_dies(wire):
    sent, made, sniffer = wire
    sniffer([], dies=True)
    with pytest.raises(RuntimeError, match="sniffer stopped"):
        loop.run("s1-e0", 5.0, flood=False)
    assert made[0].stops == 0                       # stop() on a dead sniffer would raise "Not running"
