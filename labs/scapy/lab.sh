#!/bin/sh
# lab.sh — build and drive the Scapy lab: one network namespace per node, in one container.
# Run it inside the scapy-lab container (see README.md); it needs NET_ADMIN and SYS_ADMIN.
#
#   ./lab.sh up [s1 r1 r2]               boot nodes (default: all) plus the links whose ends are both booted
#   ./lab.sh down                        stop everything (bg jobs, FRR, http) and remove the namespaces
#   ./lab.sh vtysh rN 'cmd' ['cmd' ...]  run vtysh commands on rN; prints the output only
#   ./lab.sh sh <node> cmd [args ...]    run a command inside that node's namespaces
#   ./lab.sh py <node> <session.py>      replay a session file as a >>> transcript (repl.py), in that node
#   ./lab.sh pcap <node> <if> <secs> [bpf]  capture for secs seconds; prints the pcap path
#   ./lab.sh wait-converged [secs]       wait until every router-router adjacency is Up and the LSDBs have
#                                        been stable for 5 s (default timeout 60 s)
#   ./lab.sh unit [pytest args]          run the speaker's offline unit tests (no namespaces)
#   ./lab.sh bg <node> <secs> cmd ...    run "timeout <secs> cmd ..." in that node in the background;
#                                        output goes to /tmp/bg-<node>.log
#   ./lab.sh bg-wait <node> <regex> [secs]  wait until a line of the bg log matches (default 30 s)
#   ./lab.sh bg-log <node>               print the bg log
#   ./lab.sh bg-stop <node>              stop the bg job
#   ./lab.sh harness [pytest args]       up, wait-converged, pytest harness in s1 (-q unless args), down;
#                                        exits with pytest's status or 10/11/12/130 (see cmd_harness)
#
# py, unit, bg and harness run with cwd /lab, PYTHONPATH=/lab and /opt/venv/bin first on PATH.
# Exit codes: 0 ok, 2 usage / lab already up, 3 timeout (wait-converged, bg-wait); harness: see cmd_harness.
# Node PIDs live in /run/scapy-lab/<node>.pid (the holder process of each namespace),
# bg job PIDs in /run/scapy-lab/bg-<node>.pid.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
TOPO=$HERE/topo.tsv
RUN=/run/scapy-lab
STABLE=5
VENV=/opt/venv

die() { echo "lab.sh: $*" >&2; exit 2; }
topo() { grep -v -e '^#' -e '^[[:space:]]*$' "$TOPO"; }
all_nodes() { topo | awk -F'\t' '$1=="host"||$1=="router"{print $2}'; }
routers() { topo | awk -F'\t' '$1=="router"{print $2}'; }
is_router() { routers | grep -qx "$1"; }
pidof_ns() { cat "$RUN/$1.pid" 2>/dev/null; }
nsx() { n=$1; shift; nsenter -t "$(pidof_ns "$n")" -n -u "$@"; }
is_up() { [ -f "$RUN/$1.pid" ] && [ -d "/proc/$(pidof_ns "$1")" ]; }
need_up() { is_up "$1" || die "$2: $1 is not up"; }
in_set() { case " $SET " in *" $1 "*) return 0;; esac; return 1; }
# The environment py, unit, bg and harness run in.
pyenv() { cd "$HERE" && env PYTHONPATH="$HERE" PATH="$VENV/bin:$PATH" "$@"; }

live_pids() {  # holder PIDs that are still alive
  for f in "$RUN"/*.pid; do
    [ -f "$f" ] || continue
    case $f in "$RUN"/bg-*) continue;; esac
    p=$(cat "$f"); [ -d "/proc/$p" ] && echo "$p"
  done
}

# Start a holder process in fresh net+uts namespaces; record its PID.
spawn_ns() {
  mine=$(readlink /proc/self/ns/net)
  unshare -n -u sh -c "hostname $1; exec sleep 100000000" >/dev/null 2>&1 </dev/null &
  p=$!
  echo "$p" > "$RUN/$1.pid"
  i=0
  while [ "$(readlink "/proc/$p/ns/net")" = "$mine" ]; do
    i=$((i + 1)); [ $i -gt 100 ] && die "namespace for $1 did not appear"
    sleep 0.05
  done
}

mac_of() {  # rN-eI -> 02:00:00:00:0N:0I; s1-eI -> 02:00:00:00:99:0I
  node=${1%%-*}; i=${1##*-e}
  case $node in
    s1) n=99 ;;
    r*) n=$(printf '%02x' "${node#r}") ;;
    *) die "mac_of: unknown node $node" ;;
  esac
  printf '02:00:00:00:%s:%02x' "$n" "$i"
}

cmd_up() {
  SET=${*:-$(all_nodes | tr "\n" " ")}
  for n in $SET; do all_nodes | grep -qx "$n" || die "up: unknown node: $n"; done
  if [ -n "$(live_pids)" ]; then die "up: lab already up (run ./lab.sh down first)"; fi
  rm -rf "$RUN"; mkdir -p "$RUN"
  topo > "$RUN/topo.rows"   # loops read this file so they run in this shell and die() aborts up

  for n in $SET; do spawn_ns "$n"; done
  while IFS='	' read -r kind name a b rest; do
    [ "$kind" = link ] || continue
    na=${a%%:*}; nb=${b%%:*}; ia=${a#*:}; ib=${b#*:}
    in_set "$na" && in_set "$nb" || continue
    ip link add "$ia" address "$(mac_of "$ia")" type veth peer name "$ib" address "$(mac_of "$ib")" \
      || die "up: cannot create veth $ia <-> $ib"
    ip link set "$ia" netns "$(pidof_ns "$na")" || die "up: cannot move $ia into $na"
    ip link set "$ib" netns "$(pidof_ns "$nb")" || die "up: cannot move $ib into $nb"
  done < "$RUN/topo.rows"

  # Bring up lo and the veths only: a kernel with tunnel modules loaded also puts fallback devices
  # (tunl0, gre0, sit0, ...) in every new namespace, and those stay down.
  for n in $SET; do
    nsx "$n" ip link set lo up || die "up: cannot bring up lo in $n"
    for ifn in $(nsx "$n" ip -o link show type veth | awk -F': ' '{sub(/@.*/, "", $2); print $2}'); do
      nsx "$n" ip link set "$ifn" up || die "up: cannot bring up $ifn in $n"
    done
  done

  # Hosts: one address and a default route, set here (no FRR). Only if their link exists.
  while IFS='	' read -r kind name ifn addr gw; do
    [ "$kind" = host ] && in_set "$name" || continue
    nsx "$name" ip link show "$ifn" >/dev/null 2>&1 || continue
    nsx "$name" ip addr add "$addr" dev "$ifn" || die "up: cannot address $ifn in $name"
    nsx "$name" ip route add default via "$gw" || die "up: cannot add the default route in $name"
  done < "$RUN/topo.rows"

  # Routers: config, then one FRR instance each, named after the router.
  for r in $SET; do
    is_router "$r" || continue
    d=/etc/frr/$r
    mkdir -p "$d" "/var/run/frr/$r" "/var/lib/frr/$r"
    printf 'zebra=yes\nmgmtd=yes\nisisd=yes\nstaticd=no\nvtysh_enable=yes\nwatchfrr_options=""\n' > "$d/daemons"
    : > "$d/vtysh.conf"
    cp "$HERE/configs/$r.conf" "$d/frr.conf"
    chown -R frr:frr "$d" "/var/run/frr/$r" "/var/lib/frr/$r"
  done
  for r in $SET; do
    is_router "$r" || continue
    nsx "$r" /usr/lib/frr/frrinit.sh start "$r" > "$RUN/$r.init.log" 2>&1 || echo "lab.sh: frrinit start $r failed (see $RUN/$r.init.log)" >&2
  done

  # HTTP listeners. zebra adds the address asynchronously, so wait for it before binding.
  while IFS='	' read -r kind r addr port; do
    [ "$kind" = http ] && in_set "$r" || continue
    mkdir -p "$RUN/www-$r"; echo "hello from $r" > "$RUN/www-$r/index.html"
    # A plain command, not the nsx function: a backgrounded function runs in a forked shell that keeps
    # the caller's stdout open, and a capture's pipe would then never close.
    nsenter -t "$(pidof_ns "$r")" -n -u sh -c "i=0; until ip -o addr show | grep -q ' $addr/'; do i=\$((i + 1)); [ \$i -gt 100 ] && exit 1; sleep 0.1; done
      cd $RUN/www-$r && exec python3 -m http.server $port --bind $addr" > "$RUN/http-$r.log" 2>&1 < /dev/null &
  done < "$RUN/topo.rows"
}

# PIDs of router $1's FRR processes (watchfrr first). They run as user frr, and without
# CAP_SYS_PTRACE root cannot read another user's /proc/<pid>/ns/net, so the namespace sweep in
# cmd_down would miss them; match their command line (-N <router>) instead.
frr_pids() {
  ps -o pid,args | awk -v r="$1" '$2 ~ /^\/usr\/lib\/frr\// && index($0 " ", " -N " r " ") {
    if ($2 ~ /watchfrr$/) print $1; else rest = rest " " $1 } END { print rest }'
}

cmd_down() {
  [ -d "$RUN" ] || return 0
  for f in "$RUN"/bg-*.pid; do [ -f "$f" ] && kill -9 "-$(cat "$f")" 2>/dev/null; done
  for r in $(routers); do
    for p in $(frr_pids "$r"); do kill -9 "$p" 2>/dev/null; done
  done
  for f in "$RUN"/*.pid; do
    [ -f "$f" ] || continue
    p=$(cat "$f"); [ -d "/proc/$p" ] || continue
    ns=$(readlink "/proc/$p/ns/net")
    for q in /proc/[0-9]*; do   # every process in that namespace: FRR daemons, http, bg jobs
      [ "$(readlink "$q/ns/net" 2>/dev/null)" = "$ns" ] && kill -9 "${q#/proc/}" 2>/dev/null
    done
  done
  for f in "$RUN"/*.pid; do [ -f "$f" ] && wait "$(cat "$f")" 2>/dev/null; done
  rm -rf "$RUN" /etc/frr/r[0-9]* /var/run/frr/r[0-9]* /var/lib/frr/r[0-9]* 2>/dev/null
  return 0
}

cmd_vtysh() {
  [ $# -ge 2 ] || die "usage: lab.sh vtysh rN 'cmd' ['cmd' ...]"
  r=$1; shift
  is_router "$r" || die "vtysh: $r is not a router"
  need_up "$r" vtysh
  n=$#; i=0
  while [ $i -lt $n ]; do c=$1; shift; set -- "$@" -c "$c"; i=$((i + 1)); done
  vtysh -N "$r" "$@"
}

cmd_sh() {
  [ $# -ge 2 ] || die "usage: lab.sh sh <node> cmd [args ...]"
  need_up "$1" sh
  nsx "$@"
}

cmd_py() {
  [ $# -eq 2 ] || die "usage: lab.sh py <node> <session.py>"
  need_up "$1" py
  [ -f "$HERE/$2" ] || die "py: no such session: $2"
  n=$1; f=$2
  pyenv nsenter -t "$(pidof_ns "$n")" -n -u "$VENV/bin/python" "$HERE/repl.py" "$f"
}

cmd_pcap() {
  [ $# -ge 3 ] || die "usage: lab.sh pcap <node> <if> <secs> [bpf]"
  n=$1; ifn=$2; secs=$3; shift 3
  need_up "$n" pcap
  out=/tmp/$n-$ifn.pcap
  nsx "$n" timeout -s INT "$secs" tcpdump -nn -i "$ifn" -w "$out" "$@" >/dev/null 2>&1
  echo "$out"
}

# Sorted "router lsp-id seq" lines for every booted router.
snapshot() {
  for r in $(routers); do
    is_up "$r" || continue
    vtysh -N "$r" -c 'show isis database' 2>/dev/null | awk -v r="$r" '
      $1 ~ /\.[0-9a-f][0-9a-f]-[0-9a-f][0-9a-f]$/ {
        for (i = 2; i <= NF; i++) if ($i ~ /^0x[0-9a-f]+$/) { print r, $1, $i; break } }'
  done | sort
}

# Prints each "<router> <ifname>" whose router-router link has no Up neighbor (both ends booted).
adj_missing() {
  topo | awk -F'\t' '$1=="link"{print $3, $4}' | while read -r a b; do
    na=${a%%:*}; nb=${b%%:*}
    is_router "$na" && is_router "$nb" && is_up "$na" && is_up "$nb" || continue
    for e in "$a" "$b"; do
      r=${e%%:*}; ifn=${e#*:}
      vtysh -N "$r" -c 'show isis neighbor' 2>/dev/null | awk -v i="$ifn" '$2==i && $4=="Up"{f=1} END{exit !f}' || echo "$r $ifn"
    done
  done
}

cmd_wait() {
  limit=${1:-60}
  case $limit in ''|*[!0-9]*) die "wait-converged: bad timeout: $limit";; esac
  [ -d "$RUN" ] || die "wait-converged: lab is not up"
  start=$(date +%s); last=""; since=$start
  while :; do
    now=$(date +%s)
    snap=$(snapshot)
    if [ -n "$snap" ] && [ -z "$(adj_missing)" ]; then
      cur=$(printf '%s' "$snap" | cksum)
      if [ "$cur" != "$last" ]; then last=$cur; since=$now; fi
      [ $((now - since)) -ge $STABLE ] && return 0
    else
      last=""; since=$now
    fi
    if [ $((now - start)) -ge "$limit" ]; then
      echo "wait-converged: timeout after ${limit}s (LSDBs not stable for ${STABLE}s with all adjacencies up)" >&2
      exit 3
    fi
    sleep 1
  done
}

cmd_unit() {
  pyenv python -m pytest -q speaker/tests "$@"
}

cmd_bg() {
  [ $# -ge 3 ] || die "usage: lab.sh bg <node> <secs> cmd [args ...]"
  n=$1; secs=$2; shift 2
  case $secs in ''|*[!0-9]*) die "bg: bad seconds: $secs";; esac
  need_up "$n" bg
  pf=$RUN/bg-$n.pid
  if [ -f "$pf" ] && [ -d "/proc/$(cat "$pf")" ]; then die "bg: a job is already running in $n"; fi
  log=/tmp/bg-$n.log
  : > "$log"
  # No subshell: env execs setsid, which execs nsenter, which execs timeout (no fork for net/uts),
  # so $! is the job itself, and it leads its own process group: bg-stop and down kill the group,
  # so children of the command (a "sh -c" pipeline, say) die with it.
  cd "$HERE" || die "bg: cannot cd to $HERE"
  env PYTHONPATH="$HERE" PATH="$VENV/bin:$PATH" setsid nsenter -t "$(pidof_ns "$n")" -n -u timeout "$secs" "$@" > "$log" 2>&1 < /dev/null &
  echo $! > "$pf"
  echo "timeout $secs $*" > "$RUN/bg-$n.cmd"
}

cmd_bg_wait() {
  [ $# -ge 2 ] || die "usage: lab.sh bg-wait <node> <regex> [secs]"
  n=$1; re=$2; limit=${3:-30}
  case $limit in ''|*[!0-9]*) die "bg-wait: bad timeout: $limit";; esac
  log=/tmp/bg-$n.log
  [ -f "$log" ] || die "bg-wait: no bg job was started in $n"
  start=$(date +%s)
  while :; do
    grep -Eq -- "$re" "$log" && return 0
    pf=$RUN/bg-$n.pid
    if ! { [ -f "$pf" ] && [ -d "/proc/$(cat "$pf")" ]; }; then
      grep -Eq -- "$re" "$log" && return 0
      echo "bg-wait: the job in $n exited without printing /$re/" >&2; exit 3
    fi
    if [ $(($(date +%s) - start)) -ge "$limit" ]; then
      echo "bg-wait: timeout after ${limit}s waiting for /$re/" >&2; exit 3
    fi
    sleep 0.2
  done
}

cmd_bg_log() {
  [ $# -eq 1 ] || die "usage: lab.sh bg-log <node>"
  [ -f "/tmp/bg-$1.log" ] || die "bg-log: no bg job was started in $1"
  cat "/tmp/bg-$1.log"
}

cmd_bg_stop() {
  [ $# -eq 1 ] || die "usage: lab.sh bg-stop <node>"
  pf=$RUN/bg-$1.pid
  [ -f "$pf" ] || return 0
  p=$(cat "$pf")
  # BusyBox timeout execs the command in its own PID ($p) and leaves a daemonized watcher that
  # would linger until the deadline. Match it by its exact command line, saved by cmd_bg.
  if [ -f "$RUN/bg-$1.cmd" ]; then
    want=$(cat "$RUN/bg-$1.cmd")
    for w in $(ps -o pid,args | awk -v w="$want" '{a = $0; sub(/^ *[0-9]+ /, "", a)} a == w {print $1}'); do kill -9 "$w" 2>/dev/null; done
  fi
  kill -TERM "-$p" 2>/dev/null
  i=0; while [ -d "/proc/$p" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  kill -9 "-$p" 2>/dev/null
  rm -f "$pf" "$RUN/bg-$1.cmd"
  return 0
}

# Exits with pytest's status (0-5), or 10 lab already up, 11 boot failed, 12 not converged,
# 130 interrupted. Every exit but "already up" leaves the lab down.
cmd_harness() {
  [ -z "$(live_pids)" ] || { echo "lab.sh: harness: lab already up (run ./lab.sh down first)" >&2; exit 10; }
  trap 'cmd_down; exit 130' INT TERM HUP   # Ctrl-C: pytest stops first, then this tears down
  (cmd_up) || { cmd_down; exit 11; }
  (cmd_wait) || { cmd_down; exit 12; }
  [ $# -eq 0 ] && set -- -q      # quiet by default; any pytest args (e.g. -v) replace it
  pyenv nsenter -t "$(pidof_ns s1)" -n -u python -m pytest harness "$@"
  rc=$?
  trap - INT TERM HUP
  cmd_down
  exit $rc
}

[ $# -ge 1 ] || die "usage: lab.sh up|down|vtysh|sh|py|pcap|wait-converged|unit|bg|bg-wait|bg-log|bg-stop|harness ..."
sub=$1; shift
case $sub in
  up) cmd_up "$@" ;;
  down) cmd_down ;;
  vtysh) cmd_vtysh "$@" ;;
  sh) cmd_sh "$@" ;;
  py) cmd_py "$@" ;;
  pcap) cmd_pcap "$@" ;;
  wait-converged) cmd_wait "$@" ;;
  unit) cmd_unit "$@" ;;
  bg) cmd_bg "$@" ;;
  bg-wait) cmd_bg_wait "$@" ;;
  bg-log) cmd_bg_log "$@" ;;
  bg-stop) cmd_bg_stop "$@" ;;
  harness) cmd_harness "$@" ;;
  *) die "unknown command: $sub" ;;
esac
