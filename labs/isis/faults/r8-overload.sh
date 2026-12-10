#!/bin/sh
# r8-overload: set the overload bit on r6, the only L2 path between r3 and r4.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r6 'conf t' 'router isis LAB' 'set-overload-bit' >/dev/null
