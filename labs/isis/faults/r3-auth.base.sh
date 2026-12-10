#!/bin/sh
# r3-auth baseline (not a fault): hello authentication on r1-e0 and r7-e0, both with key lab-key-1.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r1 'conf t' 'interface r1-e0' 'isis password md5 lab-key-1' >/dev/null
./lab.sh vtysh r7 'conf t' 'interface r7-e0' 'isis password md5 lab-key-1' >/dev/null
