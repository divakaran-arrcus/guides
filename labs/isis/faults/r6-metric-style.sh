#!/bin/sh
# r6-metric-style: switch r7 to narrow metrics; every other router stays wide.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r7 'conf t' 'router isis LAB' 'metric-style narrow' >/dev/null
