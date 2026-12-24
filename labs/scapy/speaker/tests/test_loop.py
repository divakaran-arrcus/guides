"""loop.run offline: a fake AsyncSniffer feeds it frames, and sendp is recorded instead of sent."""
import threading
import time

import pytest

from speaker import loop
from speaker.tests.test_automaton import R1_MAC, r1_hello


class FakeSniffer:
    """Stands in for AsyncSniffer, with Scapy 2.8.0's timing: running is True from start(),
    before the socket opens; the thread stays alive while capturing; stop_cb() ends the
    capture without waiting, but does nothing before the socket is open; stop() before the
    open returns None without waiting; stop() and join() re-raise the capture thread's
    exception. open_after delays the open (started_callback) by that many
    seconds; dies=True ends the capture right after it opens, as a downed interface does;
    raises=True ends the thread by an exception, which in Scapy leaves running True."""

    def __init__(self, frames, dies=False, raises=False, open_after=0, **kw):
        self.prn, self.started_callback = kw["prn"], kw["started_callback"]
        self.frames, self.dies, self.raises, self.open_after = frames, dies, raises, open_after
        self.running, self.exception, self.stops, self.opened = False, None, 0, False
        self._end = threading.Event()
        self.thread = threading.Thread(target=self._capture, daemon=True)

    def _capture(self):
        time.sleep(self.open_after)
        self.opened = True                          # Scapy binds a working stop_cb here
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
        if self.opened:
            self._end.set()

    def join(self, *a):
        self.thread.join(*a)
        if self.exception is not None:
            raise self.exception

    def stop(self):
        if not self.running:
            raise RuntimeError("Not running ! (check .running attr)")   # what Scapy 2.8.0 raises
        self.stops += 1
        self.stop_cb()
        if not self.opened:                         # Scapy: no capture yet, nothing to join
            if self.exception is not None:
                raise self.exception
            return None
        self.join()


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
    sniffer([r1_hello(False)], open_after=1.5)     # later than OPEN_WAIT plus any grace period
    with pytest.raises(RuntimeError, match="did not start"):
        loop.run("s1-e0", 5.0, flood=False)
    made[0].thread.join(3)
    assert not made[0].thread.is_alive(), "the late sniffer kept capturing"


def test_run_raises_when_the_capture_thread_dies_by_exception(wire):
    sent, made, sniffer = wire
    sniffer([], raises=True)
    with pytest.raises(RuntimeError, match="sniffer stopped"):
        loop.run("s1-e0", 5.0, flood=False)
