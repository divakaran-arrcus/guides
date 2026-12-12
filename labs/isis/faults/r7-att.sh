#!/bin/sh
# r7-att: make r1 ignore the ATT bit in received L1 LSPs, so it no longer installs the default route
# toward its L1/L2 exits. (Replaces the planned r7-leak rung: FRR 10.7 has no L2->L1 route leaking.)
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r1 'conf t' 'router isis LAB' 'attached-bit receive ignore' >/dev/null
