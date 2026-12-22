#!/bin/sh
# r4-circuit fix: r7-e1 back to point-to-point, matching r2-e0.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r7 'conf t' 'interface r7-e1' 'isis network point-to-point' >/dev/null
