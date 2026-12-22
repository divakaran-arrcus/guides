#!/usr/bin/env bash
# remote.sh — run lab captures on a remote Linux Docker host. Runs on your workstation.
# usage: LAB_HOST=user@host [JOBS=n] [CAP_TIMEOUT=secs] [LAB_SLOT=0-7] [LAB_TTL=secs] ./remote.sh [capture-id ...]   (no ids = all)
#
# Copies this directory to ~/l3vpn-lab/ on the host, builds the image, runs run-capture.sh and check.sh,
# copies captures/ back and runs the leak gate on them here. run-capture.sh removes its containers and
# networks on every exit, and lab.sh sweeps what a killed run left once its lifetime ends. ~/l3vpn-lab/
# and the image stay on the host, so the next run is quick.
# Uses only the login's own access to Docker: no sudo, no sysctl, no module loading. If the host's
# kernel modules are missing, lab.sh stops and says which.
set -euo pipefail
: "${LAB_HOST:?set LAB_HOST=user@host}"
[[ $LAB_HOST =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*@[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || { echo "remote.sh: LAB_HOST must look like user@host" >&2; exit 2; }
cd "$(dirname "$0")"
for id in "$@"; do [[ $id =~ ^[A-Za-z0-9._-]+$ ]] || { echo "remote.sh: bad capture id: $id" >&2; exit 2; }; done
JOBS=${JOBS:-1} CAP_TIMEOUT=${CAP_TIMEOUT:-180} LAB_SLOT=${LAB_SLOT:-0} LAB_TTL=${LAB_TTL:-1800}
for n in "$JOBS" "$CAP_TIMEOUT" "$LAB_SLOT" "$LAB_TTL"; do
  [[ $n =~ ^[0-9]+$ ]] || { echo "remote.sh: JOBS, CAP_TIMEOUT, LAB_SLOT and LAB_TTL must be numbers" >&2; exit 2; }
done

SSH=(ssh -o BatchMode=yes -o ConnectTimeout=15)
RSH="ssh -o BatchMode=yes -o ConnectTimeout=15"
RDIR=l3vpn-lab
# rsync --delete makes the remote directory an exact copy, so refuse one this kit did not create.
"${SSH[@]}" "$LAB_HOST" "[ ! -e $RDIR ] || [ -f $RDIR/csc-labels.sh ]" || { echo "remote.sh: host unreachable, or ~/$RDIR there is not a copy of this kit" >&2; exit 2; }
rsync -az --delete -e "$RSH" ./ "$LAB_HOST:$RDIR/"
"${SSH[@]}" "$LAB_HOST" "cd $RDIR && docker build -q -t l3vpn-lab - < Dockerfile"
rc=0
# -tt: a Ctrl-C here reaches run-capture.sh there, so its cleanup runs.
ssh -tt -o BatchMode=yes -o ConnectTimeout=15 "$LAB_HOST" "cd $RDIR && JOBS=$JOBS CAP_TIMEOUT=$CAP_TIMEOUT LAB_SLOT=$LAB_SLOT LAB_TTL=$LAB_TTL ./run-capture.sh $* && ./check.sh $*" || rc=$?
rsync -az -e "$RSH" "$LAB_HOST:$RDIR/captures/" captures/
bash ../../scripts/leak-gate.sh captures/*.txt || rc=1
exit $rc
