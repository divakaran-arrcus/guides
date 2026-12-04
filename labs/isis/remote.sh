#!/usr/bin/env bash
# remote.sh — run lab captures on a remote x86-64 Linux Docker host. Runs on your workstation.
# usage: LAB_HOST=user@host ./remote.sh [capture-id ...]   (no ids = every row of captures.tsv)
#        CAP_TIMEOUT=<s> raises run-capture.sh's per-capture timeout (default 300 s)
#
# Capture run, in order:
#   1. rsync this directory to ~/isis-lab/ on the host
#   2. docker build -t isis-lab (the Dockerfile copies nothing, so no build context is sent)
#   3. run-capture.sh <ids> && check.sh <ids> in the container
#   4. chown /lab back to the host user (uid/gid expanded by the host's shell)
#   5. rsync captures/ back
#   6. leak-gate.sh over every capture, here (the container has no repo, git or term list)
# Only the host's sudo-free Docker is used; nothing on the host is reconfigured. NET_ADMIN and
# SYS_ADMIN (see README.md) let lab.sh build the router namespaces inside the container.
set -euo pipefail
: "${LAB_HOST:?set LAB_HOST=user@host}"
cd "$(dirname "$0")"

SSH=(ssh -o BatchMode=yes)
RSH="ssh -o BatchMode=yes"
RDIR=isis-lab
# Expanded by the host's shell after "cd isis-lab", so $PWD is the host's lab copy.
BASE='--rm --hostname isis-lab --cap-add NET_ADMIN --cap-add SYS_ADMIN -v "$PWD":/lab -w /lab'

up()    { rsync -az --delete -e "$RSH" ./ "$LAB_HOST:$RDIR/"; }
build() { "${SSH[@]}" "$LAB_HOST" "cd $RDIR && docker build -q -t isis-lab - < Dockerfile"; }

for id in "$@"; do
  [[ $id =~ ^[A-Za-z0-9._-]+$ ]] || { echo "remote.sh: bad capture id: $id" >&2; exit 2; }
done
ids="$*"
if [ -n "${CAP_TIMEOUT:-}" ]; then
  [[ $CAP_TIMEOUT =~ ^[1-9][0-9]*$ ]] || { echo "remote.sh: CAP_TIMEOUT must be a positive integer (seconds), got: $CAP_TIMEOUT" >&2; exit 2; }
fi

up; build
set +e
"${SSH[@]}" "$LAB_HOST" "cd $RDIR && docker run $BASE ${CAP_TIMEOUT:+-e CAP_TIMEOUT=$CAP_TIMEOUT} isis-lab bash -c './run-capture.sh $ids && ./check.sh $ids'"
run_rc=$?
"${SSH[@]}" "$LAB_HOST" 'cd isis-lab && docker run --rm -v "$PWD":/lab isis-lab chown -R "$(id -u):$(id -g)" /lab'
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
