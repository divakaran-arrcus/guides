#!/bin/sh
# r6-metric-style fix: r7 back to wide metrics.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r7 'conf t' 'router isis LAB' 'metric-style wide' >/dev/null
