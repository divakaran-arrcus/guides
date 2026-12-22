#!/usr/bin/env bash
# remote.sh — run lab captures on a remote x86-64 Linux Docker host. Runs on your workstation.
# usage: LAB_HOST=user@host ./remote.sh [capture-id ...]   (no ids = every row of captures.tsv)
#        CAP_TIMEOUT=<s> raises run-capture.sh's per-capture timeout (default 300 s)
#        RUN_TIMEOUT=<s> caps the image build and the whole capture run, each (default 10800 s)
#
# Capture run, in order:
#   1. rsync this directory to ~/scapy-lab/ on the host (refused if that directory is not a kit copy)
#   2. docker build -t scapy-lab (the Dockerfile copies nothing, so no build context is sent)
#   3. run-capture.sh <ids> && check.sh <ids> in a container named scapy-lab-<user>-<pid>
#   4. remove that container and chown /lab back to the host user (uid/gid expanded by the host's shell)
#   5. rsync captures/ back
#   6. leak-gate.sh over every capture, here (the container has no repo, git or term list)
# Step 4 also runs on any early exit (Ctrl-C, TERM, an error), so an interrupted run leaves no
# container behind and no root-owned files that would break the next rsync.
# Left on the host afterwards, on purpose: ~/scapy-lab/ (the kit copy and its captures) and the
# scapy-lab image (so the next build is cached). Remove both with: ssh host 'rm -rf ~/scapy-lab; docker rmi scapy-lab'
# Only the host's sudo-free Docker is used; nothing on the host is reconfigured. NET_ADMIN and
# SYS_ADMIN (see README.md) let lab.sh build the node namespaces inside the container.
set -euo pipefail
: "${LAB_HOST:?set LAB_HOST=user@host}"
[[ $LAB_HOST =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*@[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || { echo "remote.sh: LAB_HOST must look like user@host" >&2; exit 2; }
cd "$(dirname "$0")"

SSH=(ssh -o BatchMode=yes -o ConnectTimeout=15)
RSH="ssh -o BatchMode=yes -o ConnectTimeout=15"
RDIR=scapy-lab
RUN_TIMEOUT=${RUN_TIMEOUT:-10800}
NAME="scapy-lab-$(id -un | tr -cd 'A-Za-z0-9_.-')-$$"
# Expanded by the host's shell after "cd scapy-lab", so $PWD is the host's lab copy.
BASE="--rm --name $NAME --hostname scapy-lab --cap-add NET_ADMIN --cap-add SYS_ADMIN -v \"\$PWD\":/lab -w /lab"

for id in "$@"; do
  [[ $id =~ ^[A-Za-z0-9._-]+$ ]] || { echo "remote.sh: bad capture id: $id" >&2; exit 2; }
done
ids="$*"
for v in CAP_TIMEOUT RUN_TIMEOUT; do
  [ -z "${!v:-}" ] || [[ ${!v} =~ ^[1-9][0-9]*$ ]] || { echo "remote.sh: $v must be a positive integer (seconds), got: ${!v}" >&2; exit 2; }
done

# rsync --delete makes ~/scapy-lab/ an exact copy of this kit, so refuse a directory of that name
# that the kit did not create: it must be absent, carry the .scapy-lab-kit marker, or be an older
# kit copy (lab.sh and captures.tsv present).
up() {
  local rc=0
  "${SSH[@]}" "$LAB_HOST" "[ ! -e $RDIR ] || [ -e $RDIR/.scapy-lab-kit ] || { [ -f $RDIR/lab.sh ] && [ -f $RDIR/captures.tsv ]; } || exit 3" || rc=$?
  case $rc in
    0) ;;
    3) echo "remote.sh: ~/$RDIR on the host was not created by this kit; move it away first" >&2; exit 2 ;;
    *) echo "remote.sh: cannot check ~/$RDIR on the host (ssh exit $rc: unreachable host or login refused?)" >&2; exit 2 ;;
  esac
  rsync -az --delete -e "$RSH" ./ "$LAB_HOST:$RDIR/"
}
build() { "${SSH[@]}" "$LAB_HOST" "cd $RDIR && timeout $RUN_TIMEOUT docker build -q -t scapy-lab - < Dockerfile"; }

# Remove the capture container (if still there) and give the files back to the host user.
cleaned=0
cleanup() {
  [ $cleaned -eq 0 ] || return 0
  cleaned=1
  "${SSH[@]}" "$LAB_HOST" "docker rm -f $NAME >/dev/null 2>&1; cd $RDIR 2>/dev/null && docker image inspect scapy-lab >/dev/null 2>&1 && timeout 300 docker run --rm -v \"\$PWD\":/lab scapy-lab chown -R \"\$(id -u):\$(id -g)\" /lab" || true
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

up; build
set +e
"${SSH[@]}" "$LAB_HOST" "cd $RDIR && timeout -k 30 $RUN_TIMEOUT docker run $BASE ${CAP_TIMEOUT:+-e CAP_TIMEOUT=$CAP_TIMEOUT} scapy-lab bash -c './run-capture.sh $ids && ./check.sh $ids'"
run_rc=$?
cleanup
set -e
mkdir -p captures
rsync -az -e "$RSH" "$LAB_HOST:$RDIR/captures/" captures/

gate=$(git rev-parse --show-toplevel)/scripts/leak-gate.sh
set +e
"$gate" captures/*.txt
leak_rc=$?
set -e
[ $leak_rc -eq 0 ] || { echo "remote.sh: leak gate failed (exit $leak_rc)" >&2; exit 1; }
exit $run_rc
