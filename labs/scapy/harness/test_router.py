"""Tests of the lab's routers, written with Scapy, run from s1."""
import time

from scapy.all import ICMP, IP, send

from conftest import armed_sniffer, neighbor_state, r1_seq_of, vtysh, wait_for


def test_adjacency_up(start_speaker):
    h = start_speaker(wait=False)
    assert wait_for(lambda: h.status.get("state") == "Up", 30), (h.status, h.error)
    assert wait_for(lambda: neighbor_state("r1", "scapy") == "Up", 30), vtysh("r1", "show isis neighbor")


def test_prefix_on_r2(start_speaker):
    """A prefix no other test uses, so only this run's LSP can put it on r2:
    r1 keeps an earlier run's LSP until its lifetime (1200 s) runs out. The old
    and new copies can both be seq 1, and r1 may keep its own until its next CSNP
    (every 10 s) makes the speaker outrank it, hence 20 s."""
    start_speaker(prefix="203.0.113.97/32")
    holds = lambda: "203.0.113.97/32" in vtysh("r1", "show isis database detail scapy.00-00")
    assert wait_for(holds, 20), vtysh("r1", "show isis database detail scapy.00-00")
    assert wait_for(lambda: "203.0.113.97/32" in vtysh("r2", "show ip route isis"), 10)


def test_restart_replaces_stale_lsp(start_speaker):
    """After a restart, r1 ends up holding the new content, whatever the seq race does.

    The first run advertises 203.0.113.98/32, the restarted one .99. The new run
    starts at seq 1, or just above r1's copy if it saw that copy first. At seq 1
    r1 sees the same seq with a different checksum. FRR
    sometimes takes the new copy at once, and sometimes keeps its own and lists it
    in the next CSNP, which makes the speaker outrank it with seq 2 (both measured).
    Either way it converges on the new content, and then stays put."""
    holds = lambda pfx: pfx in vtysh("r1", "show isis database detail scapy.00-00")
    h1 = start_speaker(prefix="203.0.113.98/32")
    assert wait_for(lambda: holds("203.0.113.98/32"), 20)   # earlier tests may have left a .99 copy
    h1.stop()
    prior = r1_seq_of("scapy.00-00")             # r1 still holds the first run's copy
    assert prior is not None
    assert holds("203.0.113.98/32")

    h2 = start_speaker()
    def converged():
        d = vtysh("r1", "show isis database detail scapy.00-00")
        return ("203.0.113.99/32" in d and "203.0.113.98/32" not in d
                and r1_seq_of("scapy.00-00") == h2.status["lsp_seq"] >= prior)
    assert wait_for(converged, 20), (prior, h2.status, vtysh("r1", "show isis database detail scapy.00-00"))

    first = r1_seq_of("scapy.00-00")
    time.sleep(12)                               # longer than r1's 10 s CSNP interval
    assert h2.alive and h2.status["state"] == "Up", (h2.status, h2.error)
    assert r1_seq_of("scapy.00-00") == first == h2.status["lsp_seq"]   # no churn


def test_sniffer_armed_before_send(lab):
    for i in range(20):
        s = armed_sniffer("s1-e0", "icmp and src host 198.51.100.1")
        send(IP(dst="198.51.100.1") / ICMP(id=0x5CA9, seq=i), verbose=False)
        time.sleep(1)
        s.stop()
        replies = [p for p in s.results if p[ICMP].type == 0 and p[ICMP].id == 0x5CA9 and p[ICMP].seq == i]
        assert len(replies) == 1, f"try {i}: {len(replies)} replies"
