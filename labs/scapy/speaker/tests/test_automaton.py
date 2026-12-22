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


@pytest.fixture
def flooding(spk):
    spk.flood = True
    return spk


def csnp(entries):
    """An r1 CSNP over the whole LSP ID space listing (lsp_id, seq, cksum, lifetime) entries."""
    from scapy.all import LLC
    from scapy.contrib.isis import ISIS_CommonHdr, ISIS_L1_CSNP, ISIS_LspEntry, ISIS_LspEntryTlv
    from speaker.isis_pdus import ALL_L1_IS
    return Dot3(raw(Dot3(dst=ALL_L1_IS, src=R1_MAC) / LLC(dsap=0xfe, ssap=0xfe, ctrl=3) / ISIS_CommonHdr() /
                    ISIS_L1_CSNP(sourceid="0000.0000.0001.00", tlvs=[ISIS_LspEntryTlv(entries=[
                        ISIS_LspEntry(lspid=i, seqnum=s, checksum=c, lifetime=t) for i, s, c, t in entries])])))


def sent_lsps(spk):
    from scapy.contrib.isis import ISIS_L1_LSP
    return [Dot3(raw(p))[ISIS_L1_LSP] for p in spk.sent if p.haslayer(ISIS_L1_LSP)]


def test_flood_originates_once_up(flooding, capsys):
    next_state(IsisSpeaker.rx_down, flooding, r1_hello(True))
    IsisSpeaker.UP.atmt_origfunc(flooding)          # what entering UP runs
    assert [l.seqnum for l in sent_lsps(flooding)] == [1]
    assert flooding.status["lsp_seq"] == 1
    assert next_state(IsisSpeaker.rx_up, flooding, r1_hello(True)) is None
    assert len(sent_lsps(flooding)) == 1            # same LAN ID: no re-origination
    assert "lsp seq 1" in capsys.readouterr().out


def test_flood_answers_csnp_that_lacks_us_and_asks_once(flooding, capsys):
    next_state(IsisSpeaker.rx_down, flooding, r1_hello(True))
    IsisSpeaker.UP.atmt_origfunc(flooding)
    c = csnp([("0000.0000.0001.00-00", 3, 0x1111, 1100), ("0000.0000.0002.00-00", 2, 0x2222, 1100)])
    next_state(IsisSpeaker.rx_up, flooding, c)
    next_state(IsisSpeaker.rx_up, flooding, c)
    out = capsys.readouterr().out
    assert out.count("psnp req 2") == 1             # only after the first CSNP
    assert [l.seqnum for l in sent_lsps(flooding)] == [1, 1, 1]   # originated, then resent twice


def test_flood_reissues_after_purge_of_our_lsp(flooding):
    next_state(IsisSpeaker.rx_down, flooding, r1_hello(True))
    IsisSpeaker.UP.atmt_origfunc(flooding)
    ours = sent_lsps(flooding)[0]
    next_state(IsisSpeaker.rx_up, flooding, csnp([(ours.lspid, 1, ours.checksum, 0)]))
    assert [l.seqnum for l in sent_lsps(flooding)][-1] == 2


def test_seq_exhausted_matches_loop(flooding, capsys):
    next_state(IsisSpeaker.rx_down, flooding, r1_hello(True))
    IsisSpeaker.UP.atmt_origfunc(flooding)
    ours = sent_lsps(flooding)[0]
    next_state(IsisSpeaker.rx_up, flooding, csnp([(ours.lspid, 0xFFFFFFFF, 0x0001, 1100)]))
    next_state(IsisSpeaker.rx_up, flooding, csnp([(ours.lspid, 0xFFFFFFFF, 0x0001, 1100)]))   # r1 keeps listing it
    next_state(IsisSpeaker.rx_up, flooding, csnp([(ours.lspid, 0xFFFFFFFF, 0x0002, 1100)]))
    out = capsys.readouterr().out
    assert out.count("seq exhausted\n") == 1 and out.count("state SeqExhausted\n") == 1
    assert flooding.status["state"] == "SeqExhausted"
    assert flooding.status["lsp_seq"] == 1                                  # frozen: never originates again
    assert next_state(IsisSpeaker.rx_up, flooding, r1_hello(False)) is None    # frozen: no Init
    assert flooding.status["state"] == "SeqExhausted"


def test_flood_resends_when_dis_holds_older_copy(flooding):
    next_state(IsisSpeaker.rx_down, flooding, r1_hello(True))
    IsisSpeaker.UP.atmt_origfunc(flooding)
    ours = sent_lsps(flooding)[0]
    next_state(IsisSpeaker.rx_up, flooding, csnp([(ours.lspid, 1, ours.checksum, 0)]))   # purge -> we go to 2
    n = len(sent_lsps(flooding))
    next_state(IsisSpeaker.rx_up, flooding, csnp([(ours.lspid, 1, 0x7777, 1100)]))      # DIS still on 1
    assert [l.seqnum for l in sent_lsps(flooding)][n:] == [2]                           # resend ours, no bump


def test_refresh_after_refresh_every(flooding):
    from speaker.isis_pdus import REFRESH_EVERY
    next_state(IsisSpeaker.rx_down, flooding, r1_hello(True))
    IsisSpeaker.UP.atmt_origfunc(flooding)
    flooding.hold_until = float("inf")
    flooding.tick()
    assert [l.seqnum for l in sent_lsps(flooding)] == [1]           # not due yet
    flooding.own_at -= REFRESH_EVERY + 1
    flooding.tick()
    assert [l.seqnum for l in sent_lsps(flooding)] == [1, 2]        # refreshed with the next seq
