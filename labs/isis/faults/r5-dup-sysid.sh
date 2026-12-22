#!/bin/sh
# r5-dup-sysid: give r7 r3's system ID (0000.0000.0003). r3 and r7 are not neighbours, so both adjacencies stay up.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r7 'conf t' 'router isis LAB' 'no net 49.0001.0000.0000.0007.00' 'net 49.0001.0000.0000.0003.00' >/dev/null
