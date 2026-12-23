"""Fixtures for testing the lab's routers from s1 with Scapy.

pytest runs inside s1's network namespace (./lab.sh harness). It never boots
or tears down the lab; it only checks that the lab is there.
"""
import re
import subprocess
import threading
import time

import pytest
from scapy.all import AsyncSniffer

from speaker import loop

IFACE = "s1-e0"
SPEAKER_HOLD = loop.HOLDTIME    # the holdtime the speaker's hellos ask r1 for


def vtysh(router, *cmds):
    """Run show commands on a router. FRR's vty sockets live in the container's
    filesystem, not in a network namespace, so this works from s1."""
    args = ["vtysh", "-N", router]
    for c in cmds:
        args += ["-c", c]
    return subprocess.run(args, capture_output=True, text=True, check=True, timeout=30).stdout


def wait_for(pred, timeout, every=0.5):
    """Poll pred() until it returns something truthy or timeout runs out; return its last value."""
    end = time.monotonic() + timeout
    while True:
        v = pred()
        if v or time.monotonic() >= end:
            return v
        time.sleep(every)


def neighbor_state(router, name):
    """State of `name` in the router's `show isis neighbor`, or None if absent.

    FRR shows a neighbor by system ID until that neighbor's LSP (with its
    hostname TLV) arrives, then by hostname, so accept either for the speaker."""
    names = {name, "0000.0000.0099"} if name == "scapy" else {name}
    for line in vtysh(router, "show isis neighbor").splitlines():
        f = line.split()
        if len(f) >= 4 and f[0] in names:
            return f[3]
    return None


def r1_seq_of(lsp_id):
    """The seq r1's LSDB holds for lsp_id ("scapy.00-00" or "0000.0000.0001.00-00"), or None."""
    out = vtysh("r1", f"show isis database {lsp_id}")
    m = re.search(r"^\S+\s+\*?\s*\d+\s+0x([0-9a-f]{8})\s", out, re.M)
    return int(m.group(1), 16) if m else None


class SpeakerHandle:
    """loop.run in a daemon thread. status is its live status dict; error is the
    exception that ended the thread, if one did."""

    def __init__(self, flood, prefix, wait=True):
        self.status = {}
        self.error = None
        self._stop = threading.Event()
        self._thread = threading.Thread(
            target=self._run, kwargs=dict(flood=flood, prefix=prefix), daemon=True)
        self._thread.start()
        try:
            up = not wait or wait_for(self.up_both, 30)
        except BaseException:               # a vtysh error: the caller never gets this handle to stop
            self._stop.set()
            raise
        if not up:
            msg = f"adjacency never Up on both sides: {self.status} {self.error!r}"
            try:
                self.stop()
            except RuntimeError as e:
                msg += f"; and {e}"
            pytest.fail(msg)

    def _run(self, **kw):
        try:
            loop.run(IFACE, 3600, stop=self._stop, status=self.status, **kw)
        except BaseException as e:
            self.error = e
            raise

    @property
    def alive(self):
        return self._thread.is_alive()

    def up_both(self):
        """Up on both sides: the speaker is Up when r1's hello lists it; r1 is Up
        when the speaker's hello lists r1, which comes a little later."""
        return self.status.get("state") == "Up" and neighbor_state("r1", "scapy") == "Up"

    def stop(self):
        """Stop the speaker, then wait until r1 has dropped the adjacency.
        Raises RuntimeError if the thread will not stop or r1 keeps the adjacency."""
        if self._stop.is_set():
            return
        self._stop.set()
        self._thread.join(10)
        if self._thread.is_alive():
            raise RuntimeError("speaker thread still running 10 s after stop")
        if not wait_for(lambda: neighbor_state("r1", "scapy") is None, SPEAKER_HOLD + 5):
            raise RuntimeError(f"r1 still lists the speaker: {neighbor_state('r1', 'scapy')}")


@pytest.fixture(scope="session")
def lab():
    try:
        state = neighbor_state("r1", "r2")
    except (OSError, subprocess.SubprocessError) as e:
        state = f"vtysh failed: {e}"
    assert state == "Up", f"lab not up (r1-r2: {state}): run the suite with ./lab.sh harness"


@pytest.fixture
def start_speaker(lab):
    """A factory: start_speaker(flood=True, prefix=None, wait=True) starts loop.run in a thread
    and returns a SpeakerHandle, once r1 and the speaker are Up unless wait=False.
    Every speaker it started is stopped at teardown, even if stopping one fails."""
    handles = []

    def start(flood=True, prefix=None, wait=True):
        h = SpeakerHandle(flood, prefix, wait)
        handles.append(h)
        return h

    yield start
    errors = []
    for h in handles:
        try:
            h.stop()
        except Exception as e:   # a vtysh error too: still stop the rest
            errors.append(repr(e))
    if errors:
        pytest.fail("speaker teardown: " + "; ".join(errors))


@pytest.fixture
def speaker(start_speaker):
    """One plain running speaker; yields its live status dict."""
    yield start_speaker().status


def armed_sniffer(iface, bpf):
    """An AsyncSniffer that is already capturing when this returns.

    AsyncSniffer.start() returns before the capture socket is open; anything
    sent in that gap is lost. started_callback fires once it is open. Stop it
    with stop(), which returns the packets: join() only waits, it does not stop
    the capture, and results stays None until stop(). Scapy 2.8.0 rejects
    AsyncSniffer(timeout=...).
    """
    armed = threading.Event()
    s = AsyncSniffer(iface=iface, filter=bpf, started_callback=armed.set)
    s.start()
    if not armed.wait(5):
        # stop() is a no-op until the socket is open. A failed open ends the
        # thread with s.exception set. One that opens within the next second is
        # stopped here; one that opens later keeps sniffing until the process ends.
        s.thread.join(1)
        if armed.is_set():
            s.stop()
        raise RuntimeError(f"sniffer did not start in 5 s: {s.exception!r}")
    return s
