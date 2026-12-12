#!/bin/sh
# r8-overload fix: clear r6's overload bit.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh vtysh r6 'conf t' 'router isis LAB' 'no set-overload-bit' >/dev/null
