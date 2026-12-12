#!/bin/sh
# r4-circuit: make r7-e1 (the r2-r7 link) a broadcast circuit; r2-e0 stays point-to-point.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r7 'conf t' 'interface r7-e1' 'no isis network point-to-point' >/dev/null
