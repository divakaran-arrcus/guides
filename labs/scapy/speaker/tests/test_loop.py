"""loop.run offline: a fake AsyncSniffer feeds it frames, and sendp is recorded instead of sent."""
import threading
import time

import pytest

from speaker import loop
from speaker.tests.test_automaton import R1_MAC, r1_hello


class FakeSniffer:
    """Stands in for AsyncSniffer, with Scapy 2.8.0's timing: running is True from start(),
    before the socket opens; the thread stays alive while capturing; stop_cb() ends the
    capture without waiting. open_after delays the open (started_callback) by that many
    seconds; dies=True ends the capture right after it opens, as a downed interface does;
    raises=True ends the thread by an exception, which in Scapy leaves running True."""

    def __init__(self, frames, dies=False, raises=False, open_after=0, **kw):
        self.prn, self.started_callback = kw["prn"], kw["started_callback"]
        self.frames, self.dies, self.raises, self.open_after = frames, dies, raises, open_after
        self.running, self.exception, self.stops = False, None, 0
        self._end = threading.Event()
        self.thread = threading.Thread(target=self._capture, daemon=True)

    def _capture(self):
        time.sleep(self.open_after)
        self.started_callback()
        for f in self.frames:
            self.prn(f)
        if self.raises:
            self.exception = ValueError("dissector error")
            return                                  # running stays True, as in Scapy 2.8.0
        if self.dies:
            self.exception = OSError("interface down")
            self._end.set()
        self._end.wait()
        self.running = False

    def start(self):
        self.running = True
        self.thread.start()

    def stop_cb(self):
        self._end.set()

    def stop(self):
        if not self.running:
            raise RuntimeError("Not running ! (check .running attr)")   # what Scapy 2.8.0 raises
        self.stops += 1
        self.stop_cb()
        self.thread.join()


@pytest.fixture
def wire(monkeypatch):
    """Patch loop's sniffer and sendp. Returns (sent frames, the sniffers made, a setter)."""
    sent, made = [], []

    def sniffer(frames, **opts):
        def make(**kw):
            s = FakeSniffer(frames, **opts, **kw)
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
    assert made[0].stops == 1 and not made[0].thread.is_alive()


def test_run_raises_when_the_sniffer_dies(wire):
    sent, made, sniffer = wire
    sniffer([], dies=True)
    with pytest.raises(RuntimeError, match="sniffer stopped"):
        loop.run("s1-e0", 5.0, flood=False)
    assert made[0].stops == 0                       # stop() on a dead sniffer would raise "Not running"


def test_a_sniffer_that_opens_after_run_gave_up_stops_itself(wire, monkeypatch):
    sent, made, sniffer = wire
    monkeypatch.setattr(loop, "OPEN_WAIT", 0.2)
    sniffer([r1_hello(False)], open_after=0.6)
    with pytest.raises(RuntimeError, match="did not start"):
        loop.run("s1-e0", 5.0, flood=False)
    made[0].thread.join(2)
    assert not made[0].thread.is_alive(), "the late sniffer kept capturing"


def test_run_raises_when_the_capture_thread_dies_by_exception(wire):
    sent, made, sniffer = wire
    sniffer([], raises=True)
    with pytest.raises(RuntimeError, match="sniffer stopped"):
        loop.run("s1-e0", 5.0, flood=False)
