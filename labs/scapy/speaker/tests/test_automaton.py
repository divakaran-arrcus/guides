"""IsisSpeaker's states and its hello handling, offline: no sockets, no control thread."""
import pytest
from scapy.all import ATMT, Dot3, raw
from scapy.contrib.isis import ISIS_IsNeighbourTlv, ISIS_L1_LAN_Hello

from speaker.automaton import IsisSpeaker
from speaker.isis_pdus import SPEAKER, iih

R1_MAC = "02:00:00:00:01:00"


def r1_hello(lists_us, lan_id="0000.0000.0001.10"):
    """An r1 LAN hello, built from our own builder and re-sourced as r1."""
    f = Dot3(raw(iih([SPEAKER["mac"]] if lists_us else [], lan_id=lan_id, holdtime=30)))
    f.src = R1_MAC
    f[ISIS_L1_LAN_Hello].sourceid = "0000.0000.0001"
    f[ISIS_L1_LAN_Hello].priority = 64
    return Dot3(raw(f))


@pytest.fixture
def spk():
    """An IsisSpeaker that never ran __init__, so it opens no socket and starts no thread."""
    s = IsisSpeaker.__new__(IsisSpeaker)
    s.setup(iface="s1-e0", duration=60, flood=False)
    s.sent = []
    s.send = s.sent.append
    return s


def next_state(cond, spk, pkt):
    try:
        cond(spk, pkt)
    except ATMT.NewStateRequested as e:
        spk.where = e.state          # what entering the state does when the automaton runs
        return e.state
    return None


def test_automaton_states():
    assert set(IsisSpeaker.states) == {"DOWN", "INIT", "UP", "END"}
    assert [s.atmt_state for s in IsisSpeaker.initial_states] == ["DOWN"]
    assert IsisSpeaker.states["END"].atmt_final
    assert not any(IsisSpeaker.states[s].atmt_final for s in ("DOWN", "INIT", "UP"))


def test_automaton_transitions_offline(spk):
    assert next_state(IsisSpeaker.rx_down, spk, r1_hello(False)) == "INIT"
    assert spk.status["neighbor_mac"] == R1_MAC
    assert spk.status["lan_id"] == "0000.0000.0001.10"
    assert next_state(IsisSpeaker.rx_init, spk, r1_hello(False)) is None   # same state: no re-entry
    assert next_state(IsisSpeaker.rx_init, spk, r1_hello(True)) == "UP"
    assert next_state(IsisSpeaker.rx_up, spk, r1_hello(True)) is None
    assert next_state(IsisSpeaker.rx_up, spk, r1_hello(False)) == "INIT"   # r1 dropped us


def test_automaton_ignores_lsps_until_up(spk):
    from speaker.isis_pdus import lsp
    assert next_state(IsisSpeaker.rx_down, spk, Dot3(raw(lsp(1, None)))) is None
    assert spk.sent == []
