#!/bin/sh
# r9-boss: three faults at once, one per tree branch: r4-circuit (adjacency), r6-metric-style and
# r8-overload (route). Undo with the three matching .fix.sh scripts.
# Run from labs/isis inside the isis-lab container. Idempotent.
set -eu
cd "$(dirname "$0")/.."
faults/r4-circuit.sh
faults/r6-metric-style.sh
faults/r8-overload.sh
