#!/bin/sh
# r7-att fix: let r1 act on the ATT bit again.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r1 'conf t' 'router isis LAB' 'no attached-bit receive ignore' >/dev/null
