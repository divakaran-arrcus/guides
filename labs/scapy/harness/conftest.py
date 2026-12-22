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
SPEAKER_HOLD = 10       # the holdtime the speaker's hellos ask r1 for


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
    def __init__(self, flood, prefix):
        self.status = {}
        self._stop = threading.Event()
        self._thread = threading.Thread(
            target=loop.run, args=(IFACE, 3600),
            kwargs=dict(flood=flood, stop=self._stop, status=self.status, prefix=prefix), daemon=True)
        self._thread.start()
        # Up on both sides: the speaker is Up when r1's hello lists it; r1 is Up when
        # the speaker's hello lists r1, which comes a little later.
        both = lambda: self.status.get("state") == "Up" and neighbor_state("r1", "scapy") == "Up"
        if not wait_for(both, 30):
            self.stop()
            pytest.fail(f"adjacency never Up on both sides: {self.status}")

    def stop(self):
        """Stop the speaker, then wait until r1 has dropped the adjacency."""
        if self._stop.is_set():
            return
        self._stop.set()
        self._thread.join(10)
        wait_for(lambda: neighbor_state("r1", "scapy") is None, SPEAKER_HOLD + 5)


@pytest.fixture(scope="session")
def lab():
    assert neighbor_state("r1", "r2") == "Up", "lab not up: run the suite with ./lab.sh harness"


@pytest.fixture
def start_speaker(lab):
    """A factory: start_speaker(flood=True, prefix=None) starts loop.run in a thread and returns
    once r1 and the speaker are Up. Every speaker it started is stopped at teardown."""
    handles = []

    def start(flood=True, prefix=None):
        h = SpeakerHandle(flood, prefix)
        handles.append(h)
        return h

    yield start
    for h in handles:
        h.stop()


@pytest.fixture
def speaker(start_speaker):
    """One plain running speaker; yields its live status dict."""
    yield start_speaker().status


def armed_sniffer(iface, bpf):
    """An AsyncSniffer that is already capturing when this returns.

    AsyncSniffer.start() returns before the capture socket is open; anything
    sent in that gap is lost. started_callback fires once it is open. Stop it
    with stop() or join(timeout=...); Scapy 2.8.0 rejects AsyncSniffer(timeout=...).
    """
    armed = threading.Event()
    s = AsyncSniffer(iface=iface, filter=bpf, started_callback=armed.set)
    s.start()
    if not armed.wait(5):
        s.stop()
        raise RuntimeError("sniffer did not start")
    return s
