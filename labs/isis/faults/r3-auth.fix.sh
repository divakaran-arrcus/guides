#!/bin/sh
# r3-auth fix: put r7-e0's key back to lab-key-1, matching r1-e0.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r7 'conf t' 'interface r7-e0' 'isis password md5 lab-key-1' >/dev/null
