#!/usr/bin/env bash
# lab.sh — build and drive the L3VPN lab: one container per router, one Docker network per link.
# Run it on the machine where Docker runs (Linux; see README.md for a Mac). It only calls docker.
#
#   ./lab.sh up [-v variant] node ...        boot nodes plus every link whose ends are all booted
#   ./lab.sh down                            remove this lab's containers and networks
#   ./lab.sh check-clean                     exit 1 if anything is left or the kernel's module list changed
#   ./lab.sh wait-converged [secs]           wait for all neighbors and stable routes (default 60 s)
#   ./lab.sh until node 'show ...' ERE [secs]  wait until a show command matches (default 40 s)
#   ./lab.sh vtysh node 'cmd' ['cmd' ...]    run vtysh commands; prints the output only
#   ./lab.sh settle [secs]                  wait for stable routes only; use it after breaking something
#   ./lab.sh show node 'cmd' ['cmd' ...]     like vtysh, with a prompt line, without the BGP legend
#   ./lab.sh run node cmd [args ...]         like sh, with a prompt line
#   ./lab.sh sh node cmd [args ...]          run a command in a node
#   ./lab.sh pcap node ifname secs [filter]  capture, then print one line per packet
#   ./lab.sh decode node ifname secs 'capture filter' 'display filter'   capture, then print tshark -V
#
# Exit codes: 0 ok, 1 not clean, 2 usage / preflight / lab already up, 3 timeout.
# LAB_SLOT (0-7, default 0) names a lab, so several can run side by side.
# LAB_TTL (default 1800) is how long containers live if nobody runs "down", in seconds.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SLOT=${LAB_SLOT:-0}
case $SLOT in [0-7]) ;; *) echo "lab.sh: LAB_SLOT must be 0-7" >&2; exit 2 ;; esac
ME=u$(id -u)s$SLOT; PRE="l3vpn-$ME-"; LABEL=l3vpn-lab
IMG=l3vpn-lab
TTL=${LAB_TTL:-1800}
STATE=${TMPDIR:-/tmp}/l3vpn-lab-$ME
EP=com.docker.network.endpoint
TAB=$(printf '\t')

die() { echo "lab.sh: $*" >&2; exit 2; }
rows() { grep -v -e '^#' -e '^[[:space:]]*$' "$HERE/topo.tsv"; }
dx() { local n=$1; shift; docker exec "$PRE$n" "$@"; }
booted() { cat "$STATE/nodes" 2>/dev/null; }
is_up() { booted | grep -qx -- "$1" || die "$1 is not up"; }
modules() { docker run --rm --network none --entrypoint sh "$IMG" -c 'ls /sys/module' 2>/dev/null; }
conf_of() {  # <node> <variant>
  if [ -f "$HERE/variants/$2/$1.conf" ]; then echo "$HERE/variants/$2/$1.conf"
  elif [ -f "$HERE/configs/$1.conf" ]; then echo "$HERE/configs/$1.conf"; fi
}

mac_of() {  # r2-c11 -> 02:00:00:00:02:4b
  local n=${1%%-*} i=${1##*-} node idx
  case $n in
    r*) node=${n#r} ;; ce*) node=$((64 + ${n#ce})) ;;
    cc1) node=97 ;; cp1) node=98 ;; cc2) node=99 ;; *) die "no MAC rule for $1" ;;
  esac
  case $i in e*) idx=${i#e} ;; c*) idx=$((64 + ${i#c})) ;; esac
  printf '02:00:00:00:%02x:%02x' "$node" "$idx"
}

remove() {  # remove the containers, then the networks, matching the docker filters given
  local ids
  ids=$(docker ps -aq "$@"); [ -z "$ids" ] || docker rm -f $ids >/dev/null
  ids=$(docker network ls -q "$@"); [ -z "$ids" ] || docker network rm $ids >/dev/null
}

sweep_expired() {  # a killed run leaves objects behind; remove them once their lifetime is over
  local e now; now=$(date +%s)
  for e in $( { docker ps -a --filter "label=$LABEL=$ME" --format '{{.Label "l3vpn-expires"}}'
                docker network ls --filter "label=$LABEL=$ME" --format '{{.Label "l3vpn-expires"}}'; } | sort -u); do
    [ "$e" -gt "$now" ] || remove --filter "label=$LABEL=$ME" --filter "label=l3vpn-expires=$e"
  done
}

boot_node() {  # <node> <variant>; reads $STATE/links (net node if vrf mtu)
  local n=$1 conf vrfs="" args nets=() net node ifn vrf mtu d ds=""
  conf=$(conf_of "$n" "$2")
  while IFS=$TAB read -r net node ifn vrf mtu; do
    [ "$node" = "$n" ] || continue
    nets+=(--network "\"name=$PRE$net\",\"mac-address=$(mac_of "$ifn")\",\"driver-opt=$EP.ifname=$ifn\",\"driver-opt=$EP.sysctls=net.mpls.conf.IFNAME.input=1,net.ipv6.conf.IFNAME.disable_ipv6=0,net.ipv4.conf.IFNAME.rp_filter=0\"")
    [ "$vrf" = - ] || vrfs="$vrfs $vrf:$ifn"
  done < "$STATE/links"
  args=(--name "$PRE$n" --hostname "$n" --label "$LABEL=$ME" --label "l3vpn-expires=$EXP"
        --cap-add NET_ADMIN --cap-add SYS_ADMIN)
  for d in net.mpls.platform_labels=100000 net.vrf.strict_mode=1 \
           net.ipv4.conf.all.forwarding=1 net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.default.rp_filter=0 \
           net.ipv6.conf.all.forwarding=1 net.ipv6.conf.all.disable_ipv6=0 net.ipv6.conf.default.disable_ipv6=0; do
    args+=(--sysctl "$d")
  done
  docker run -d "${args[@]}" "${nets[@]}" "$IMG" sleep "$TTL" >/dev/null || return 1
  # Drop the addresses Docker assigned, create the VRFs, then start only the daemons the config uses.
  grep -q '^router bgp' "$conf" && ds="$ds bgpd"; grep -q '^router ospf' "$conf" && ds="$ds ospfd"
  grep -q '^router isis' "$conf" && ds="$ds isisd"; grep -q '^mpls ldp' "$conf" && ds="$ds ldpd"
  { echo "set -e; for i in \$(ls /sys/class/net | grep '^$n-'); do ip -4 addr flush dev \$i; done"
    for d in $vrfs; do
      echo "ip link show dev ${d%%:*} >/dev/null 2>&1 || { ip link add name ${d%%:*} type vrf table $(rows | awk -F'\t' -v v="${d%%:*}" '$1=="vrf"&&$2==v{print $3}'); ip link set dev ${d%%:*} up; }"
      echo "ip link set dev ${d#*:} master ${d%%:*}"
    done
    echo "for d in $ds; do sed -i \"s/^\$d=no/\$d=yes/\" /etc/frr/daemons; done"
    echo ": > /etc/frr/vtysh.conf; : > /etc/frr/frr.conf; chown -R frr:frr /etc/frr"
    echo "/usr/lib/frr/frrinit.sh start >/tmp/frr-start.log 2>&1 || { cat /tmp/frr-start.log >&2; exit 1; }"
    # Load the config once, after every daemon is up. Letting each daemon load it during startup makes
    # them compete for one lock and lose lines. FRR also skips a line it can't parse; fail on that.
    echo "cat > /etc/frr/frr.conf <<'FRRCONF'"; cat "$conf"; echo FRRCONF
    echo 'for t in 1 2 3 4 5 6; do vtysh -b >/tmp/frr-load.log 2>&1 || true; grep -q "locked by another" /tmp/frr-load.log || break; sleep 1; done'
    echo 'if grep -E "^line [0-9]+:|locked by another|% Unknown" /tmp/frr-load.log >&2; then exit 1; fi'
  } | docker exec -i "$PRE$n" sh || { echo "lab.sh: $n did not start" >&2; return 1; }
}

cmd_up() {
  local v=base n SET kind name a b mtu vars ok m i=$((SLOT * 32)) net pids=() rc=0
  if [ "${1:-}" = -v ]; then v=${2:?}; shift 2; fi
  [ $# -ge 1 ] || die "usage: lab.sh up [-v variant] node ..."
  [ "$v" = base ] || [ -d "$HERE/variants/$v" ] || die "up: no such variant: $v"
  for n in "$@"; do [ -n "$(conf_of "$n" "$v")" ] || die "up: no config for $n in variant $v"; done
  docker image inspect "$IMG" >/dev/null 2>&1 || die "image $IMG not found (docker build -t $IMG - < Dockerfile)"
  mkdir -p "$STATE"; modules > "$STATE/modules.now"
  for m in mpls_router mpls_iptunnel vrf; do   # needed, but never loaded from here
    grep -qx "$m" "$STATE/modules.now" || die "kernel module $m is not loaded where Docker runs; see README.md"
  done
  sweep_expired
  [ -z "$(docker ps -aq --filter "label=$LABEL=$ME")$(docker network ls -q --filter "label=$LABEL=$ME")" ] || die "up: lab already up (run ./lab.sh down first)"
  mv "$STATE/modules.now" "$STATE/modules.before"
  SET=" $* "; EXP=$(($(date +%s) + TTL)); echo "$v" > "$STATE/variant"
  printf '%s\n' "$@" > "$STATE/nodes"; : > "$STATE/links"; : > "$STATE/nets"
  while IFS=$TAB read -r kind name a b mtu vars; do
    case $kind in link) m="$a,$b" ;; lan) vars=$mtu; mtu=$b; m=$a ;; *) continue ;; esac
    [ "$vars" = '*' ] || case ",$vars," in *",$v,"*) ;; *) continue ;; esac
    ok=1; for n in ${m//,/ }; do case $SET in *" ${n%%:*} "*) ;; *) ok=0 ;; esac; done
    [ $ok = 1 ] || continue
    echo "$name$TAB$mtu$TAB$i" >> "$STATE/nets"; i=$((i + 1))
    for n in ${m//,/ }; do
      a=${n#*:}; case $a in *@*) b=${a#*@}; a=${a%@*} ;; *) b=- ;; esac
      printf '%s\t%s\t%s\t%s\t%s\n' "$name" "${n%%:*}" "$a" "$b" "$mtu" >> "$STATE/links"
    done
  done < <(rows)
  # Docker needs a subnet per network; no router uses these addresses, and "isolated" keeps the host off the link.
  while IFS=$TAB read -r net mtu i; do
    docker network create --internal --label "$LABEL=$ME" --label "l3vpn-expires=$EXP" --subnet "198.18.$i.0/24" \
      -o com.docker.network.driver.mtu="$mtu" -o com.docker.network.bridge.gateway_mode_ipv4=isolated "$PRE$net" >/dev/null &
    pids+=($!)
  done < "$STATE/nets"
  for n in ${pids[@]+"${pids[@]}"}; do wait "$n" || rc=1; done
  [ $rc = 0 ] || { cmd_down; die "up: could not create the networks. All logins on a host share slots 0-7: try another LAB_SLOT. Otherwise 198.18.0.0/16 is in use"; }
  pids=(); for n in "$@"; do boot_node "$n" "$v" & pids+=($!); done
  for n in "${pids[@]}"; do wait "$n" || rc=1; done
  [ $rc = 0 ] || { cmd_down; die "up: a node failed to start"; }
  return 0
}

cmd_down() {
  remove --filter "label=$LABEL=$ME"
  rm -f "$STATE/nodes" "$STATE/links" "$STATE/nets" "$STATE/variant"
}

cmd_check_clean() {
  local rc=0
  [ -z "$(docker ps -aq --filter "label=$LABEL=$ME")$(docker network ls -q --filter "label=$LABEL=$ME")" ] || { echo "check-clean: lab objects remain" >&2; rc=1; }
  if [ -f "$STATE/modules.before" ]; then
    modules | diff "$STATE/modules.before" - >&2 || { echo "check-clean: the kernel's module list changed" >&2; rc=1; }
  fi
  return $rc
}

# Runs in a node. $1 = addresses of all booted nodes, $2 = LDP neighbors to expect. Prints "wait: ..." for each
# missing neighbor, then a route checksum. A daemon that hangs must not hang the lab, or look converged.
PROBE='
v() { timeout 5 vtysh -c "$1" 2>/dev/null; [ $? -lt 124 ] || echo "wait: no answer to: $1" >&2; }
have=" $(ls /sys/class/net | tr "\n" " ") "; c=/etc/frr/frr.conf
if grep -q "^router isis" $c; then
  v "show isis neighbor" > /tmp/isis
  awk "/^interface /{i=\$2;p=1} /isis passive/{p=0} /ip router isis/&&i!=\"lo\"{r[i]=1} /point-to-point/{t[i]=1} END{for(i in r)print i,(t[i]?1:2)}" $c | while read i n; do
    case $have in *" $i "*) u=$(awk -v i=$i "\$2==i&&\$4==\"Up\"" /tmp/isis | wc -l); [ $u -ge $n ] || echo "wait: isis $i";; esac; done
fi
if grep -q "^router bgp" $c; then
  v "show bgp vrf all neighbors json" | awk -v a=" $1 " "/^ *\"[0-9a-f.:]+\":\\{/{split(\$0,x,\"\\\"\");n=x[2]} /\"bgpState\"/{if(index(a,\" \" n \" \")&&!/Established/)print \"wait: bgp\",n}"
fi
if grep -q "^router ospf" $c; then
  want=$(awk "/^interface /{i=\$2} /ip ospf area/&&i!=\"lo\"{print i}" $c | while read i; do case $have in *" $i "*) echo x;; esac; done | wc -l)
  got=$(v "show ip ospf vrf all neighbor" | grep -c " Full/"); [ $got -ge $want ] || echo "wait: ospf $got/$want"
fi
if grep -q "^mpls ldp" $c; then
  n=$(v "show mpls ldp neighbor" | grep -c OPERATIONAL); [ $n -ge $2 ] || echo "wait: ldp $n/$2"
fi
{ ip route show table all; ip -6 route show table all; ip -M route; } | grep -v -e "^fe80" -e "^multicast" | sed "s/nhid [0-9]*//; s/ expires .*//" | sort | cksum'

ldp_peers() {  # <node>: how many booted nodes on its links run LDP, if it does
  local v p n=0; v=$(cat "$STATE/variant")
  grep -q '^mpls ldp' "$(conf_of "$1" "$v")" || { echo 0; return; }
  for p in $(awk -v me="$1" 'NR==FNR{if($2==me)on[$1]=1;next} ($1 in on)&&$2!=me{print $2}' "$STATE/links" "$STATE/links" | sort -u); do
    ! grep -q '^mpls ldp' "$(conf_of "$p" "$v")" || n=$((n + 1))
  done
  echo $n
}

cmd_wait() {  # <1 = also require neighbors> [secs]
  local strict=$1; shift
  local limit=${1:-60} start now addrs="" n out last="" since bad
  case $limit in '' | *[!0-9]*) die "wait-converged: bad timeout: $limit" ;; esac
  [ -s "$STATE/nodes" ] || die "wait-converged: lab is not up"
  for n in $(booted); do addrs="$addrs $(awk '$1=="ip"&&$2=="address"||$1=="ipv6"&&$2=="address"{sub("/.*","",$3);print $3}' "$(conf_of "$n" "$(cat "$STATE/variant")")" | tr '\n' ' ')"; done
  start=$(date +%s); since=$start
  while :; do
    out=$(for n in $(booted); do dx "$n" sh -c "$PROBE" probe "$addrs" "$(ldp_peers "$n")" 2>&1 | sed "s/^/$n /" & done; wait)
    now=$(date +%s); bad=$([ "$strict" = 0 ] || echo "$out" | grep 'wait:' | sort); out=$(echo "$out" | sort)
    if [ -n "$bad" ] || [ "$out" != "$last" ]; then since=$now; last=$out; fi
    # OSPF may hold back a changed LSA for 5 seconds, so a shorter pause does not mean that it is done.
    [ -z "$bad" ] && [ $((now - since)) -ge 6 ] && return 0
    if [ $((now - start)) -ge "$limit" ]; then
      echo "wait-converged: timeout after ${limit}s; ${bad:-routes still changing}" >&2; exit 3
    fi
    sleep 1
  done
}

cmd_until() {
  local n=$1 c=$2 re=$3 limit=${4:-40} start; is_up "$n"; start=$(date +%s)
  until dx "$n" timeout 5 vtysh -c "$c" 2>&1 | grep -Eq -- "$re"; do
    [ $(($(date +%s) - start)) -lt "$limit" ] || { echo "until: $n: '$c' never matched /$re/ in ${limit}s" >&2; exit 3; }
    sleep 1
  done
}

cmd_vtysh() { local n=$1 a=(); shift; is_up "$n"; for c in "$@"; do a+=(-c "$c"); done; dx "$n" vtysh "${a[@]}"; }

cap() { dx "$1" timeout -s INT "$3" tcpdump -nn -U -i "$2" -w "/tmp/cap-$2.pcap" ${4:+"$4"} >/dev/null 2>&1; }

[ $# -ge 1 ] || die "usage: lab.sh up|down|check-clean|wait-converged|until|vtysh|sh|pcap|decode ..."
sub=$1; shift
case $sub in
  up) cmd_up "$@" ;;
  down) cmd_down ;;
  check-clean) cmd_check_clean ;;
  wait-converged) cmd_wait 1 "$@" ;;
  settle) cmd_wait 0 "$@" ;;
  until) [ $# -ge 3 ] || die "usage: lab.sh until node 'show ...' ERE [secs]"; cmd_until "$@" ;;
  vtysh) [ $# -ge 2 ] || die "usage: lab.sh vtysh node 'cmd' ..."; cmd_vtysh "$@" ;;
  show) [ $# -ge 2 ] || die "usage: lab.sh show node 'cmd' ..."
    n=$1; shift
    for c in "$@"; do
      echo "$n# $c"
      cmd_vtysh "$n" "$c" | sed -e '/^BGP table version is/,/^RPKI validation/d' -e '/^Codes: K - kernel/,/^ *t - trapped/d' | cat -s | sed -e '1{/^$/d;}'
      echo
    done ;;
  run) [ $# -ge 2 ] || die "usage: lab.sh run node cmd ..."; is_up "$1"; n=$1; shift; echo "$n\$ $*"; dx "$n" "$@" 2>&1; echo ;;
  sh) [ $# -ge 2 ] || die "usage: lab.sh sh node cmd ..."; is_up "$1"; dx "$@" ;;
  pcap) [ $# -ge 3 ] || die "usage: lab.sh pcap node ifname secs [filter]"; is_up "$1"; cap "$@"; dx "$1" tcpdump -nn -t -r "/tmp/cap-$2.pcap" 2>/dev/null ;;
  decode) [ $# -eq 5 ] || die "usage: lab.sh decode node ifname secs 'capture filter' 'display filter'"; is_up "$1"; cap "$1" "$2" "$3" "$4"; dx "$1" tshark -r "/tmp/cap-$2.pcap" -Y "$5" -V 2>/dev/null ;;
  *) die "unknown command: $sub" ;;
esac
