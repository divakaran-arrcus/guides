#!/bin/sh
# r3-auth: change r7-e0's hello authentication key to lab-key-2 (r1-e0 keeps lab-key-1). Needs r3-auth.base.sh first.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r7 'conf t' 'interface r7-e0' 'isis password md5 lab-key-2' >/dev/null
