#!/bin/sh
# lab.sh — build and drive the IS-IS lab: one network namespace per router, in one container.
# Run it inside the isis-lab container (see README.md); it needs NET_ADMIN and SYS_ADMIN.
#
#   ./lab.sh up [rN ...]                 boot routers (default: all) plus the links/LANs whose members are all booted
#   ./lab.sh down                        stop everything and remove the namespaces
#   ./lab.sh vtysh rN 'cmd' ['cmd' ...]  run vtysh commands on rN; prints the output only
#   ./lab.sh sh rN cmd [args ...]        run a command inside rN's namespace
#   ./lab.sh wait-converged [secs]       wait until LSDBs are stable for 5 s (default timeout 90 s)
#   ./lab.sh pcap rN ifname secs [filter]  capture on rN's ifname for secs seconds; prints the pcap path
#
# Exit codes: 0 ok, 2 usage / lab already up, 3 wait-converged timeout.
# Router PIDs live in /run/isis-lab/<name>.pid (the holder process of each namespace).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
TOPO=$HERE/topo.tsv
RUN=/run/isis-lab
STABLE=5

die() { echo "lab.sh: $*" >&2; exit 2; }
topo() { grep -v -e '^#' -e '^[[:space:]]*$' "$TOPO"; }
all_routers() { topo | awk -F'\t' '$1=="router"{print $2}'; }
pidof_ns() { cat "$RUN/$1.pid" 2>/dev/null; }
nsx() { n=$1; shift; nsenter -t "$(pidof_ns "$n")" -n -u "$@"; }
in_set() { case " $SET " in *" $1 "*) return 0;; esac; return 1; }

live_pids() {  # holder PIDs that are still alive
  for f in "$RUN"/*.pid; do
    [ -f "$f" ] || continue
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

mac_of() {  # rN-eI -> 02:00:00:00:0N:0I
  n=${1#r}; n=${n%%-*}; i=${1##*-e}
  printf '02:00:00:00:%02x:%02x' "$n" "$i"
}

# Create a veth pair in the container namespace and move one end into rA's namespace;
# the other end goes to rB's namespace ($3 = router) or the LAN bridge ($3 = lan name).
mkveth() {  # <ifA> <routerA> <ifB-or-peername> <macB-or-empty> <dest-ns-name>
  if [ -n "$4" ]; then
    ip link add "$1" address "$(mac_of "$1")" type veth peer name "$3" address "$4"
  else
    ip link add "$1" address "$(mac_of "$1")" type veth peer name "$3"
  fi
  ip link set "$1" netns "$(pidof_ns "$2")"
  ip link set "$3" netns "$(pidof_ns "$5")"
}

cmd_up() {
  SET=${*:-$(all_routers | tr "\n" " ")}
  for r in $SET; do all_routers | grep -qx "$r" || die "up: unknown router: $r"; done
  if [ -n "$(live_pids)" ]; then die "up: lab already up (run ./lab.sh down first)"; fi
  rm -rf "$RUN"; mkdir -p "$RUN"

  for r in $SET; do spawn_ns "$r"; done
  topo | while IFS='	' read -r kind name a b c rest; do
    [ "$kind" = lan ] || continue
    all=1; for m in $a $b $c $rest; do in_set "${m%%:*}" || all=0; done
    [ $all = 1 ] || continue
    echo "$name" >> "$RUN/lans"
  done
  [ -f "$RUN/lans" ] && for l in $(cat "$RUN/lans"); do
    spawn_ns "$l"
    nsx "$l" ip link add br0 type bridge
    nsx "$l" ip link set br0 up
  done

  # links and LANs
  topo | while IFS='	' read -r kind name a b c rest; do
    case $kind in
      link)
        ra=${a%%:*}; rb=${b%%:*}; ia=${a#*:}; ib=${b#*:}
        in_set "$ra" && in_set "$rb" || continue
        mkveth "$ia" "$ra" "$ib" "$(mac_of "$ib")" "$rb" ;;
      lan)
        grep -qx "$name" "$RUN/lans" 2>/dev/null || continue
        for m in $a $b $c $rest; do
          r=${m%%:*}; i=${m#*:}
          mkveth "$i" "$r" "$name-$r" "" "$name"
          nsx "$name" ip link set "$name-$r" master br0
          nsx "$name" ip link set "$name-$r" up
        done ;;
    esac
  done

  # configs, then FRR (one instance per router, named after it)
  for r in $SET; do
    d=/etc/frr/$r
    mkdir -p "$d" "/var/run/frr/$r" "/var/lib/frr/$r"
    printf 'zebra=yes\nmgmtd=yes\nisisd=yes\nstaticd=no\nvtysh_enable=yes\nwatchfrr_options=""\n' > "$d/daemons"
    : > "$d/vtysh.conf"
    cp "$HERE/configs/$r.conf" "$d/frr.conf"
    chown -R frr:frr "$d" "/var/run/frr/$r" "/var/lib/frr/$r"
    nsx "$r" ip link set lo up
    for ifn in $(nsx "$r" ip -o link show | awk -F": " '{sub(/@.*/, "", $2); print $2}'); do nsx "$r" ip link set "$ifn" up; done
  done
  for r in $SET; do
    nsx "$r" /usr/lib/frr/frrinit.sh start "$r" > "$RUN/$r.init.log" 2>&1 || echo "lab.sh: frrinit start $r failed (see $RUN/$r.init.log)" >&2
  done
}

cmd_down() {
  [ -d "$RUN" ] || return 0
  for f in "$RUN"/*.pid; do
    [ -f "$f" ] || continue
    p=$(cat "$f"); [ -d "/proc/$p" ] || continue
    ns=$(readlink "/proc/$p/ns/net")
    for q in /proc/[0-9]*; do   # every process in that namespace, FRR daemons included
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
  [ -f "$RUN/$r.pid" ] || die "vtysh: $r is not up"
  n=$#; i=0
  while [ $i -lt $n ]; do c=$1; shift; set -- "$@" -c "$c"; i=$((i + 1)); done
  vtysh -N "$r" "$@"
}

cmd_sh() {
  [ $# -ge 2 ] || die "usage: lab.sh sh rN cmd [args ...]"
  [ -f "$RUN/$1.pid" ] || die "sh: $1 is not up"
  nsx "$@"
}

# Sorted "router level lsp-id seq" lines for every booted router.
snapshot() {
  for f in "$RUN"/r*.pid; do
    [ -f "$f" ] || continue
    r=$(basename "$f" .pid)
    vtysh -N "$r" -c 'show isis database' 2>/dev/null | awk -v r="$r" '
      /Level-1/ {lv=1} /Level-2/ {lv=2}
      $1 ~ /\.[0-9a-f][0-9a-f]-[0-9a-f][0-9a-f]$/ {
        for (i = 2; i <= NF; i++) if ($i ~ /^0x[0-9a-f]+$/) { print r, "L" lv, $1, $i; break } }'
  done | sort
}

# How many circuits per router must have an Up adjacency: its links/LANs with another booted member.
want_adj() {
  topo | awk -F'\t' -v set=" $(ls "$RUN" | sed -n 's/\.pid$//p' | tr '\n' ' ') " '
    function up(m) { split(m, x, ":"); return index(set, " " x[1] " ") > 0 }
    $1=="link" { if (up($3) && up($4)) { split($3,a,":"); split($4,b,":"); w[a[1]]++; w[b[1]]++ } }
    $1=="lan"  { n=0; for (i=3;i<=NF;i++) if (up($i)) n++
                 if (n==NF-2) for (i=3;i<=NF;i++) { split($i,a,":"); w[a[1]]++ } }
    END { for (r in w) print r, w[r] }'
}

adj_ok() {
  want_adj | while read -r r n; do
    have=$(vtysh -N "$r" -c 'show isis neighbor' 2>/dev/null | awk '$4=="Up"{print $2}' | sort -u | wc -l)
    [ "$have" -ge "$n" ] || echo "$r"
  done
}

cmd_wait() {
  limit=${1:-90}
  case $limit in ''|*[!0-9]*) die "wait-converged: bad timeout: $limit";; esac
  [ -d "$RUN" ] || die "wait-converged: lab is not up"
  start=$(date +%s); last=""; since=$start
  while :; do
    now=$(date +%s)
    cur=$(snapshot | cksum)
    if [ -n "$(snapshot)" ] && [ -z "$(adj_ok)" ]; then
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

cmd_pcap() {
  [ $# -ge 3 ] || die "usage: lab.sh pcap rN ifname secs [filter]"
  r=$1; ifn=$2; secs=$3; shift 3
  [ -f "$RUN/$r.pid" ] || die "pcap: $r is not up"
  out=/tmp/$r-$ifn.pcap
  nsx "$r" timeout -s INT "$secs" tcpdump -nn -i "$ifn" -w "$out" "$@" >/dev/null 2>&1
  echo "$out"
}

[ $# -ge 1 ] || die "usage: lab.sh up|down|vtysh|sh|wait-converged|pcap ..."
sub=$1; shift
case $sub in
  up) cmd_up "$@" ;;
  down) cmd_down ;;
  vtysh) cmd_vtysh "$@" ;;
  sh) cmd_sh "$@" ;;
  wait-converged) cmd_wait "$@" ;;
  pcap) cmd_pcap "$@" ;;
  *) die "unknown command: $sub" ;;
esac
