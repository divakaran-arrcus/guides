# Scapy lab kit

A Scapy host and two FRR routers, each in its own network namespace inside one container, plus
the pipeline that produced every terminal capture in `scapy-guide.html`. Everything runs on Linux
x86-64 inside the `scapy-lab` container. Scapy runs only in `s1`, whose one link leads to `r1`, so
nothing it sends can leave the lab.

```
  s1 (Scapy, no FRR)        r1 (FRR, IS-IS L1)            r2 (FRR, IS-IS L1)
  198.51.100.100 s1-e0 ---- r1-e0 198.51.100.1/24
                            r1-e1 192.0.2.0/31 ---------- r2-e0 192.0.2.1/31
                            lo 203.0.113.1                lo 203.0.113.2, HTTP on :8080
```

## Requirements

- Docker on an x86-64 Linux host. No sudo: the user only needs to run containers.
- The `scapy-lab` image: the pinned FRR 10.7.1 image plus `tcpdump`, `tshark`, `iptables` and a
  Python venv (`/opt/venv`) with `scapy==2.8.0` and `pytest==9.2.0`.
- Two capabilities, `NET_ADMIN` and `SYS_ADMIN`, and nothing else from the host. The kit uses them
  only on namespaces it creates. `SYS_ADMIN` is still a broad capability, so keep Docker's default
  seccomp and AppArmor profiles (the kit changes neither) and grant it only to this image. Not used:
  `--privileged`, `--sysctl`, AppArmor or seccomp options, the host network, named volumes or networks.

## Build the image

```sh
docker build -t scapy-lab - < Dockerfile
```

The Dockerfile copies nothing in, so it needs no build context. The base image is pinned by digest,
and Scapy and pytest by exact version.

## Start a shell in it

From this directory:

```sh
docker run -it --rm --hostname scapy-lab --cap-add NET_ADMIN --cap-add SYS_ADMIN \
  -v "$PWD":/lab -w /lab scapy-lab bash
```

| Flag | Why |
|---|---|
| `--rm` | The container, its namespaces and veths, and every FRR and Scapy process die with it. Nothing is left on the host. |
| `--hostname scapy-lab` | Fixed, neutral hostname, so captures never show the real machine's name. |
| `--cap-add NET_ADMIN` | Create veth pairs, set MACs, add addresses and routes, and add the one `iptables` rule a TCP lesson needs, all inside the container's namespaces. Scapy's raw sockets need `NET_RAW`, which Docker grants by default. |
| `--cap-add SYS_ADMIN` | Only for `unshare` and `nsenter`: one network and UTS namespace per node. |
| `-v "$PWD":/lab -w /lab` | Work on the kit in place; captures land in `captures/`. |

## Quick start

Inside the container:

```sh
./lab.sh up                                  # boot s1, r1, r2 and their links
./lab.sh wait-converged                      # r1-r2 adjacency up, LSDBs stable for 5 s
./lab.sh vtysh r1 'show isis neighbor' 'show isis database'
./lab.sh sh s1 /opt/venv/bin/python -c 'from scapy.all import *; print(conf.iface)'
./lab.sh down                                # tear everything down
```

For an interactive Scapy prompt in `s1`: `./lab.sh sh s1 /opt/venv/bin/scapy`.

## `lab.sh`

| Command | Does |
|---|---|
| `./lab.sh up [s1 r1 r2]` | Boot the nodes named (default: all three) plus every link whose two ends are booted. Refuses to start on top of a running lab (exit 2, `already up`). |
| `./lab.sh down` | Stop any background job, every FRR instance and the HTTP listener, and remove the namespaces. Safe to run when nothing is up. |
| `./lab.sh wait-converged [secs]` | Wait until every router-to-router adjacency is up and the databases have been stable for 5 s. Timeout 60 s by default (exit 3). |
| `./lab.sh vtysh rN 'cmd' ['cmd' …]` | Run FRR commands on `rN`; prints the output only. `'conf t' '…'` works as a sequence. |
| `./lab.sh sh <node> cmd …` | Run a command in that node's namespace. |
| `./lab.sh py <node> <session.py>` | Replay a session file through `repl.py` as a real `>>>` transcript. |
| `./lab.sh pcap <node> <if> <secs> [bpf]` | Capture on one interface for `secs` seconds; prints the pcap path, for `tshark -r` or Scapy's `rdpcap`. |
| `./lab.sh unit [pytest args]` | Run the speaker's offline unit tests (`speaker/tests`). No namespaces needed. |
| `./lab.sh bg <node> <secs> cmd …` | Run `timeout <secs> cmd …` in that node in the background, output to `/tmp/bg-<node>.log`. One job per node. |
| `./lab.sh bg-wait <node> <regex> [secs]` | Wait until a line of that log matches (default 30 s). Exit 3 on timeout, or if the job ends first. |
| `./lab.sh bg-log <node>` | Print the background job's log. |
| `./lab.sh bg-stop <node>` | Stop the background job and everything it started. |
| `./lab.sh harness [pytest args]` | `up`, `wait-converged`, the pytest suite in `harness/` from `s1`, then `down`, also on Ctrl-C. Exits with pytest's status, or 10 lab already up, 11 boot failed, 12 not converged, 130 interrupted. |

`py`, `unit`, `bg` and `harness` run with the working directory `/lab`, `PYTHONPATH=/lab` and the
venv first on `PATH`, so `python -m speaker.loop` finds both the venv's Scapy and the kit's code.

Exit codes: 0 ok, 2 usage error or lab already up, 3 timeout (`wait-converged`, `bg-wait`); `harness` has its own (above).

## Session files and `repl.py`

`sessions/<id>.py` holds the lines typed in one REPL session. `repl.py` echoes each line after a
`>>>` or `...` prompt and pushes it into Python's `code.InteractiveConsole`, so output, results
and tracebacks appear exactly where the interactive interpreter prints them. Rules:

- A blank line ends a compound statement (`def`, `for`, `with`, `if`), as at the real prompt, so a
  block has no blank lines inside it. `scripts/test/scapy-lab.test.mjs` checks this.
- A line ending in `  # hide` runs without being echoed. It is only for pacing (`time.sleep`),
  never for state the reader needs.
- A traceback doesn't stop the session. It does fail the capture, unless the capture's expect rows
  include one starting with `^Traceback`, which marks the error as the lesson.

## Topology

`topo.tsv` is the source; each router's config is `configs/rN.conf`. MACs are
`02:00:00:00:<N>:0<I>` for interface `<node>-e<I>`, where `N` is the router number and `99` for
`s1`. IS-IS area `49.0001`, all level-1, wide metrics, system IDs `0000.0000.000N`. `r1-e0` is a
broadcast circuit with priority 64, so `r1` is the DIS on the LAN that `s1` shares.

Addressing uses documentation ranges only: the LAN `198.51.100.0/24`, the r1–r2 link
`192.0.2.0/31`, loopbacks `203.0.113.N/32`.

## Captures (maintainers)

`captures.tsv` lists each capture: `id`, the source files it depends on, and the shell command.
Every command boots a fresh lab, so no capture inherits state from an earlier one.

- `./run-capture.sh [id …]` (in the container) runs `./lab.sh down` and then each row, under a
  per-capture timeout (300 s; `CAP_TIMEOUT` changes it), and writes `captures/<id>.txt`. Each row runs
  in its own process group, which is killed, and the lab taken down, on timeout or on
  Ctrl-C/TERM/HUP. Output goes to a raw file and replaces `captures/<id>.txt` only when the row has
  finished, so an interrupted run keeps the previous capture. Each file
  starts with a `# src <file> <sha256>` line per source and a `# cmd <command>` line.
- `./check.sh [id …]` matches each capture against its regexes in `expect.tsv`. They check shape,
  never timestamps, ports, sequence numbers, checksums or timers. A capture that holds a kit error
  (a line starting `lab.sh:`, `run-capture:`, `wait-converged:` or `bg-wait:`, or a vtysh
  `% Unknown command`) fails unless one of its rows starts with `^lab\.sh:`. Node tests apply both rules,
  the expect rows and the kit-error gate, so a capture that skipped `check.sh` is still caught. Prints `PASS <id>` or `FAIL <id>: <reason>`; exits 1 on any miss.
- From the repository root, `node scripts/sync-labs.mjs scapy --check` fails when a capture or
  source embedded in the guide differs from `labs/scapy/`, or when a source changed after its
  capture was taken (the `# src` hash no longer matches). `--write` refreshes the page.

## Running on a remote host

`remote.sh` runs on your workstation and drives a remote x86-64 Linux Docker host over SSH. The
host comes only from the environment; it is never written to a file.

```sh
LAB_HOST=user@host ./remote.sh                  # every capture
LAB_HOST=user@host ./remote.sh 00-env           # one capture
CAP_TIMEOUT=600 LAB_HOST=user@host ./remote.sh  # a longer per-capture timeout
RUN_TIMEOUT=3600 LAB_HOST=user@host ./remote.sh # cap the build and the whole run (default 10800 s)
```

It syncs this directory to `~/scapy-lab/` (with `--delete`, so it refuses a directory of that name
that is not a kit copy: no `.scapy-lab-kit` marker and no `lab.sh` + `captures.tsv`), builds the
image, runs `run-capture.sh` and `check.sh` in a container named `scapy-lab-<user>-<pid>` with the
flags above (build and run each under `RUN_TIMEOUT`), removes that container and hands the files
back to the host user (the container writes as root), syncs `captures/` back and runs the
repository's leak gate over them. Without a leak-term list
(`$(git rev-parse --git-common-dir)/info/leak-terms` or `$LEAK_TERMS`) the gate exits 2 and
`remote.sh` fails, by design.

The container removal and the ownership fix also run when `remote.sh` stops early (Ctrl-C, TERM or
an error), so an interrupted run leaves no container and no root-owned files behind, as long as the
host is still reachable (a SIGKILL or a lost connection skips it). Run one capture at a time per
host user: concurrent runs share `~/scapy-lab/` and the image tag. Left on the host on purpose:
`~/scapy-lab/` (the kit copy and its captures) and the `scapy-lab` image, so the next build is
cached. The image tag is generic; on a shared host, check that no one else uses it. To remove both:
`ssh user@host 'rm -rf ~/scapy-lab; docker rmi scapy-lab'`.

## Shared hosts: the rules this kit follows

| Rule | Why |
|---|---|
| Container only: every link and namespace lives inside it | Nothing appears in the host's network; other users see one container |
| Scapy only in `s1`, whose one link leads to `r1` | Crafted and malformed frames can reach only the lab's own routers |
| No `sudo`, no host sysctls, no module loads, no `--privileged` | Host settings are global; the lab works around read-only `/proc/sys` instead |
| Each capture under `CAP_TIMEOUT`; the build and the whole remote run under `RUN_TIMEOUT` | A hung lab cannot hold the host |
| `--rm`, a named capture container removed on any exit; no named volumes or networks | No container, volume or network outlives a run; only `~/scapy-lab/` and the image stay |
| Fixed `--hostname`, documentation addresses only | Captures carry no trace of the machine or a real network |

## Caveats

- **x86-64 Linux only** for the published captures. The image also builds and runs on arm64.
- **IPv4 forwarding comes from the host.** A new network namespace copies its IPv4 settings from
  the host's initial namespace, and Docker hosts normally run with `net.ipv4.ip_forward=1`. On a
  host with it off, `r1` won't forward between `s1` and `r2`.
- **Extra devices in `ip link`.** A kernel with tunnel modules loaded puts fallback devices
  (`tunl0`, `gre0`, `sit0`, …) in every new namespace. They stay down; `s1` still has exactly one veth.
- **TCP checksums look wrong on received packets.** veths offload checksums, so a reply sniffed in
  `s1` can show a bad TCP checksum. That's an artefact of the capture point, not a corrupt packet.
- **Files made by the container are root-owned on a Linux host.** `remote.sh` fixes that; by hand:
  `docker run --rm -v "$PWD":/lab scapy-lab chown -R "$(id -u):$(id -g)" /lab`
