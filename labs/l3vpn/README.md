# L3VPN lab kit

The lab behind [L3VPN from First Principles](../../l3vpn-guide.html): an RFC 4364 network of FRR 10.7.1 routers,
one container per router and one Docker network per link. The Linux kernel forwards the labeled packets, so pings
and packet captures are real.

## Needs

- Docker 28 or newer on Linux (x86-64 or arm64), with permission to run containers. No `sudo`.
- Kernel modules `mpls_router`, `mpls_iptunnel` and `vrf`, already loaded. The kit checks, and never loads them.
- Node 18+ on the machine that builds the guide.

Containers get `NET_ADMIN` and `SYS_ADMIN` and set sysctls in their own network namespace only. The kit creates its
own Docker networks (from `198.18.0.0/15`) and removes them again.

On a Mac, `./mac.sh up` creates a Podman virtual machine with those modules, `./mac.sh run <command>` runs a kit
command in it, and `./mac.sh down` deletes it. `./remote.sh` runs the kit on another Linux host over SSH.

## Use

```bash
docker build -t l3vpn-lab - < Dockerfile
./lab.sh up r1 r2 r3 r4 r5 r6 r7 ce1 ce2 && ./lab.sh wait-converged
./lab.sh vtysh r2 'show bgp ipv4 vpn'
./hops.sh 'ce1 ping -c 6 -i 0.3 -W 1 -I 10.1.1.1 10.2.2.1' r2:r2-e0 r7:r7-e2 r4:r4-e2
./rung.sh r2-rt broken          # or: before, fixed
./lab.sh down && ./lab.sh check-clean
```

`LAB_SLOT=0..7` runs labs side by side. All logins on a host share the eight slots. `rung.sh` and `run-capture.sh`
replace the lab in their slot, and refuse to start while another run is using it. Containers stop by themselves after `LAB_TTL` seconds (30 minutes).

## Files

| File | What |
|---|---|
| `topo.tsv` | every link: ends, VRFs, MTU, and the variants that use it |
| `configs/`, `variants/<name>/` | FRR configuration; a variant overrides the base file for a node |
| `lab.sh` | boots, waits, runs commands, captures packets, cleans up |
| `hops.sh` | the labels one ping carries at each interface |
| `rung.sh`, `faults/` | the 21 faults of Part II: break, look, fix |
| `csc-labels.sh` | carrier's carrier: installs by hand the PE–CE labels that FRR can't signal in a VRF |
| `captures.tsv`, `captures/` | the command behind each capture, and its output |
| `run-capture.sh` | records captures (`JOBS=5` runs five labs at once; all 94 take about ten minutes) |
| `expect.tsv`, `check.sh` | what each capture must show, and the script that checks it |

## Change something

1. Edit a config or a fault, then `./run-capture.sh <id>` and `./check.sh`. The lab test below fails for any capture older than its
   sources; `node scripts/sync-labs.mjs l3vpn --check` does the same for the ones shown in the guide.
2. From the repository root: `node scripts/sync-labs.mjs l3vpn --write`, then `node --test scripts/test/l3vpn-*.test.mjs`.

The captures in this directory come from an arm64 Linux VM (kernel 6.12) on 2026-12-22. VPN labels, interface indexes
and timers differ on every run. `remote.sh` has not been tried against a real host yet.
