#!/bin/sh
# r1-mtu: lower r1-e0's MTU to 1400 (r7-e0 stays at 1500). With hello padding, r7's full-size IIHs no longer fit r1-e0.
# Run from labs/isis inside the isis-lab container. Idempotent; changes exactly one thing.
set -eu
cd "$(dirname "$0")/.."
./lab.sh sh r1 ip link set r1-e0 mtu 1400
