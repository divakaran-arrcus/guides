#!/bin/sh
# r1-mtu fix: put r1-e0 back to the 1500-byte MTU its neighbour uses.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh sh r1 ip link set r1-e0 mtu 1500
