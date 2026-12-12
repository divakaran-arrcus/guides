# IS-IS lab kit

Seven FRR routers, each in its own network namespace inside one container, plus the fault scripts
and the pipeline that produced every terminal capture in `isis-guide.html`. Everything runs on
Linux x86-64 inside the `isis-lab` container. The kit covers the control plane only; see below.

## Requirements

- Docker on an x86-64 Linux host. No sudo: the user only needs to run containers.
- The `isis-lab` image: the pinned FRR 10.7.1 image plus `tcpdump` and `tshark`.
- Two capabilities, `NET_ADMIN` and `SYS_ADMIN`, and nothing else from the host. The kit uses them
  only on namespaces it creates. `SYS_ADMIN` is still a broad capability, so keep Docker's default
  seccomp and AppArmor profiles (the kit changes neither) and grant it only to this image. Not used: `--privileged`, `--sysctl`, AppArmor or seccomp
  options, the host network, named volumes or networks.

## Build the image

```sh
docker build -t isis-lab - < Dockerfile
```

The Dockerfile copies nothing in, so it needs no build context. The base image is pinned by digest.

## Start a shell in it

From this directory:

```sh
docker run -it --rm --hostname isis-lab --cap-add NET_ADMIN --cap-add SYS_ADMIN \
  -v "$PWD":/lab -w /lab isis-lab bash
```

| Flag | Why |
|---|---|
| `--rm` | The container, its namespaces, veths and bridges, and every FRR process die with it. Nothing is left on the host. |
| `--hostname isis-lab` | Fixed, neutral hostname, so captures never show the real machine's name. |
| `--cap-add NET_ADMIN` | Create veth pairs and bridges, set MACs and MTUs, add addresses and routes inside the container's namespaces. |
| `--cap-add SYS_ADMIN` | Only for `unshare` and `nsenter`: one network and UTS namespace per router. |
| `-v "$PWD":/lab -w /lab` | Work on the kit in place; captures land in `captures/`. |

## Control plane only

A default container mounts `/proc/sys` read-only, and the kit adds no option that changes that, so
every kernel setting the data plane needs stays at its default:

- **MPLS:** `net.mpls.platform_labels` is 0, so the kernel accepts no incoming label. FRR computes
  and shows its label table, but the kernel's is empty.
- **IPv6 transit forwarding** is off, so IPv6 captures are control plane.
- **SRv6 endpoint behaviors** need sysctls too, so the SIDs are advertised but not forwarded.

IPv4 forwarding is on in the router namespaces, which is what the traceroutes use. A new network
namespace copies its IPv4 settings from the host's initial namespace (not from the namespace that
created it), and Docker hosts normally run with `net.ipv4.ip_forward=1`; IPv6 settings start at
their defaults. Adjacencies, flooding, SPF and every IS-IS table are fully real.

## Quick start

Inside the container:

```sh
./lab.sh up                                  # boot all seven routers and their links
./lab.sh wait-converged                      # adjacencies up, LSDBs stable for 5 s
./lab.sh vtysh r1 'show isis neighbor' 'show isis database'
./lab.sh sh r1 traceroute -n 203.0.113.4
./lab.sh down                                # tear everything down
```

## `lab.sh`

| Command | Does |
|---|---|
| `./lab.sh up [rN …]` | Boot the routers named (default: all seven) plus every link and LAN whose members are all booted. Refuses to start on top of a running lab (exit 2). |
| `./lab.sh wait-converged [secs]` | Wait until every expected adjacency is up and the databases have been stable for 5 s. Timeout 90 s by default (exit 3). |
| `./lab.sh vtysh rN 'cmd' ['cmd' …]` | Run FRR commands on `rN`; prints the output only. `'conf t' '…'` works as a sequence. |
| `./lab.sh sh rN cmd …` | Run a command in `rN`'s namespace (`ip`, `ping`, `traceroute`). |
| `./lab.sh pcap rN ifname secs [filter]` | Capture on one interface for `secs` seconds; prints the pcap path, for `tshark -r`. |
| `./lab.sh down` | Stop every FRR instance and remove the namespaces. |

Exit codes: 0 ok, 2 usage error or lab already up, 3 `wait-converged` timeout.

## Topology

`topo.tsv` is the source; each router's config is `configs/rN.conf`. Interface `rN-eI` has MAC
`02:00:00:00:0N:0I`. A link or LAN is built only if every member is booted.

| Router | Level | Area |
|---|---|---|
| r1, r2 | level-1 | 49.0001 |
| r3, r7 | level-1-2 | 49.0001 |
| r4 | level-1-2 | 49.0002 |
| r5 | level-1 | 49.0002 |
| r6 | level-2-only | 49.0003 |

| Segment | Members | Metric |
|---|---|---|
| `lan1` (broadcast) | r1-e1, r2-e1, r3-e1 | default |
| `l1` | r1-e0 — r7-e0 | 20 |
| `l2` | r2-e0 — r7-e1 | default |
| `l3` | r3-e0 — r6-e0 | default |
| `l4` | r6-e1 — r4-e0 | default |
| `l5` | r7-e2 — r4-e1 | default |
| `l6` | r4-e2 — r5-e0 | default |

Addressing uses documentation ranges only: loopbacks `203.0.113.N/32` and `2001:db8::N/128`,
system IDs `0000.0000.000N`, SRGB 16000–23999 with Prefix-SID index N, SRv6 uSID locators
`fcbb:bb00:N::/48`.

## Faults

Each fault is one config change with a matching `.fix.sh`. Boot and converge first, then run a
script from this directory. Adjacency faults take up to the 30 s hold time to show.

| Script | Change |
|---|---|
| `faults/r1-mtu.sh` | r1-e0's MTU to 1400; r7-e0 stays at 1500 |
| `faults/r2-area.sh` | r2 (level-1 only) into area 49.0009 |
| `faults/r3-auth.base.sh`, then `faults/r3-auth.sh` | hello authentication on r1-e0 and r7-e0 with one key, then r7-e0's key changed |
| `faults/r4-circuit.sh` | r7-e1 made a LAN circuit; r2-e0 stays point-to-point |
| `faults/r5-dup-sysid.sh` | r7 given r3's system ID |
| `faults/r6-metric-style.sh` | r7 to narrow metrics |
| `faults/r7-att.sh` | r1 ignores the ATT bit |
| `faults/r8-overload.sh` | overload bit set on r6 |
| `faults/r9-boss.sh` | the r4, r6 and r8 faults at once; undo with their three fix scripts |

## Captures (maintainers)

`captures.tsv` lists each capture: `id`, the source files it depends on, and the shell command.
Every command boots a fresh lab, so no capture inherits an earlier fault.

- `./run-capture.sh [id …]` (in the container) runs rows under a per-capture timeout (300 s;
  `CAP_TIMEOUT` changes it) and writes `captures/<id>.txt`. Each file starts with a `# src <file> <sha256>`
  line per source and a `# cmd <command>` line.
- `./check.sh [id …]` matches each capture against its regexes in `expect.tsv`. They check shape
  (states, LSP IDs, routes present or absent), never sequence numbers, checksums or timers.
  Prints `PASS <id>` or `FAIL <id>: <reason>`; exits 1 on any miss.
- From the repository root, `node scripts/sync-labs.mjs isis --check` fails when a capture or source
  embedded in the guide differs from `labs/isis/`, or when a source changed after its capture was
  taken (the `# src` hash no longer matches). `--write` refreshes the page.

## Running on a remote host

`remote.sh` runs on your workstation and drives a remote x86-64 Linux Docker host over SSH. The
host comes only from the environment; it is never written to a file.

```sh
LAB_HOST=user@host ./remote.sh                 # every capture
LAB_HOST=user@host ./remote.sh r1.before.nbr   # one capture
CAP_TIMEOUT=600 LAB_HOST=user@host ./remote.sh # a longer per-capture timeout
RUN_TIMEOUT=3600 LAB_HOST=user@host ./remote.sh # cap the build and the whole run (default 10800 s)
```

It syncs this directory to `~/isis-lab/` (with `--delete`, so it refuses a directory of that name
that is not a kit copy: no `.isis-lab-kit` marker and no `lab.sh` + `captures.tsv`), builds the image, runs `run-capture.sh` and `check.sh` in
a container named `isis-lab-<user>-<pid>` with the flags above (build and run each under
`RUN_TIMEOUT`), removes that container and hands the files back to the host user (the container
writes as root), syncs `captures/` back and runs the repository's leak gate over them. Without a leak-term
list (`$(git rev-parse --git-common-dir)/info/leak-terms` or `$LEAK_TERMS`) the gate exits 2 and
`remote.sh` fails, by design.

The container removal and the ownership fix also run when `remote.sh` stops early (Ctrl-C, TERM or
an error), so an interrupted run leaves no container and no root-owned files behind, as long as the host is still reachable (a SIGKILL or a lost connection skips it). Run one capture at a time per host user: concurrent runs share `~/isis-lab/` and the image tag. Left on the
host on purpose: `~/isis-lab/` (the kit copy and its captures) and the `isis-lab` image, so the next
build is cached. The image tag is generic; on a shared host, check that no one else uses it. To
remove both: `ssh user@host 'rm -rf ~/isis-lab; docker rmi isis-lab'`.

## Shared hosts: the rules this kit follows

| Rule | Why |
|---|---|
| Container only: every link, bridge and namespace lives inside it | Nothing appears in the host's network; other users see one container |
| No `sudo`, no host sysctls, no `--privileged` | Host settings are global; the lab works around read-only `/proc/sys` instead |
| Each capture under `CAP_TIMEOUT`; the build and the whole remote run under `RUN_TIMEOUT` | A hung lab cannot hold the host |
| `--rm`, a named capture container removed on any exit; no named volumes or networks | No container, volume or network outlives a run; only `~/isis-lab/` and the image stay |
| Fixed `--hostname`, documentation addresses only | Captures carry no trace of the machine or a real network |

## Caveats

- **x86-64 Linux only.**
- **IPv4 forwarding comes from the host.** On a host with `net.ipv4.ip_forward=0`, every router
  namespace starts with forwarding off, and the traceroutes stop at the first router, marked as
  unreachable (`!H` or `!N`), even when IS-IS is healthy. Check `sysctl net.ipv4.ip_forward` on the host.
- **Files made by the container are root-owned on a Linux host.** `remote.sh` fixes that; by hand:
  `docker run --rm -v "$PWD":/lab isis-lab chown -R "$(id -u):$(id -g)" /lab`

<!-- cspell:words SRGB -->
