#!/usr/bin/env bash
# mac.sh — run the lab on a Mac, inside a throwaway Podman VM.
#
# Docker Desktop's kernel has no VRF support, so the lab can't run there. Podman's VM can: this script
# creates one named l3vpn-lab, loads three kernel modules inside it, and starts a Docker container in it
# that runs the kit. Nothing outside that VM changes, and "down" deletes it.
#
#   ./mac.sh up                      create the VM and build the image (downloads about 1 GB the first time)
#   ./mac.sh run ./lab.sh up r1 r7   run a kit command in it
#   ./mac.sh down                    delete the VM and everything in it
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
VM=l3vpn-lab
DIND=docker.io/library/docker:29-dind
MARK=${XDG_STATE_HOME:-$HOME/.local/state}/l3vpn-lab/vm   # says that this script created the VM
ours() { [ -f "$MARK" ] || { echo "mac.sh: a Podman machine named $VM exists, and this script did not create it. Rename or remove it yourself." >&2; exit 2; }; }
pod() { podman --connection "$VM-root" "$@"; }
command -v podman >/dev/null || { echo "mac.sh: install podman first (brew install podman)" >&2; exit 2; }

case ${1:-} in
  up)
    if podman machine inspect "$VM" >/dev/null 2>&1; then ours
    else mkdir -p "${MARK%/*}"; : > "$MARK"; podman machine init --rootful --cpus 4 --memory 4096 --disk-size 30 "$VM"; fi
    [ "$(podman machine inspect "$VM" --format '{{.State}}')" = running ] || podman machine start "$VM"
    podman machine ssh "$VM" sudo modprobe -a mpls_router mpls_iptunnel vrf
    pod container exists dind || pod run -d --name dind --privileged --pids-limit 0 --security-opt label=disable \
      -v l3vpn-dind:/var/lib/docker -v "$HERE":/lab "$DIND" >/dev/null
    pod start dind >/dev/null
    pod exec dind apk add -q --no-cache bash coreutils gawk
    for ((i = 0; ; i++)); do
      pod exec dind docker info >/dev/null 2>&1 && break
      [ $i -lt 60 ] || { echo "mac.sh: Docker did not start in the VM; its last messages:" >&2; pod logs --tail 20 dind >&2; exit 1; }
      sleep 1
    done
    pod exec -i dind docker build -q -t l3vpn-lab - < "$HERE/Dockerfile"
    ;;
  run)
    shift; [ $# -ge 1 ] || { echo "usage: mac.sh run <kit command ...>" >&2; exit 2; }
    # A signal here would end only the client. Pass it to the command in the VM, and wait while it cleans up.
    id=/tmp/l3vpn-run.$$ rc=0
    pod exec -i -w /lab -e "LAB_SLOT=${LAB_SLOT:-0}" -e "LAB_TTL=${LAB_TTL:-1800}" -e "JOBS=${JOBS:-1}" -e "CAP_TIMEOUT=${CAP_TIMEOUT:-180}" \
      dind sh -c 'echo $$ > "$0"; exec "$@"' "$id" "$@" <&0 &
    trap 'trap "" INT TERM HUP; pod exec dind sh -c "p=\$(cat $id) && kill -TERM \$p && while kill -0 \$p; do sleep 1; done; rm -f $id" 2>/dev/null; exit 130' INT TERM HUP
    wait $! || rc=$?
    pod exec dind rm -f "$id"
    exit $rc
    ;;
  down)
    podman machine inspect "$VM" >/dev/null 2>&1 || { echo "mac.sh: there is no $VM machine"; rm -f "$MARK"; exit 0; }
    ours
    podman machine stop "$VM" || true
    podman machine rm -f "$VM"
    rm -f "$MARK"
    ;;
  *) sed -n '2,12s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
