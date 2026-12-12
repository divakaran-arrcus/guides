#!/bin/sh
# r2-area: move r2 (level-1 only) into area 49.0009; its neighbours stay in 49.0001.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r2 'conf t' 'router isis LAB' 'no net 49.0001.0000.0000.0002.00' 'net 49.0009.0000.0000.0002.00' >/dev/null
