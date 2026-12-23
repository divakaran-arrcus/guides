#!/bin/bash
# run-capture.sh — run rows of captures.tsv and write captures/<id>.txt (inside the scapy-lab container).
# usage: ./run-capture.sh [id ...]        (no ids = every row)
#
# Each capture file is:
#   # src <file> <sha256>     one line per source listed in the row ("-" = none)
#   # cmd <command>
#   <combined stdout+stderr of the command>
# ANSI escape sequences (ESC [ ... letter) are removed, then C0 control bytes other than
# \t \n \r, so colour codes and stray binary bytes never reach the guide. The command's exit status is ignored:
# check.sh decides whether a capture is good.
set -u
cd "$(dirname "$0")" || exit 2

TSV=captures.tsv
ESC=$(printf '\033')
TIMEOUT=${CAP_TIMEOUT:-300}   # seconds per capture, so a hung lab cannot stall a run

rows() { grep -v -e '^#' -e '^[[:space:]]*$' "$TSV"; }

# Run one row's command in its own process group and kill the whole group when the command
# ends, or after $TIMEOUT seconds, or on Ctrl-C. timeout(1) would signal only its direct child,
# and a forked grandchild still holding the output pipe would stall the run anyway.
run_bounded() {
  setsid bash -c "$1" < /dev/null &
  local pid=$! t=0
  trap "kill -TERM -- -$pid 2>/dev/null; sleep 1; kill -KILL -- -$pid 2>/dev/null; ./lab.sh down >/dev/null 2>&1; exit 130" INT TERM HUP
  while kill -0 "$pid" 2>/dev/null && [ "$t" -lt "$TIMEOUT" ]; do sleep 1; t=$((t + 1)); done
  if kill -0 "$pid" 2>/dev/null; then
    printf '\nrun-capture: timed out after %ss\n' "$TIMEOUT"
    kill -TERM -- "-$pid" 2>/dev/null; sleep 5; kill -KILL -- "-$pid" 2>/dev/null
    ./lab.sh down >/dev/null 2>&1
  fi
  wait "$pid" 2>/dev/null
  kill -KILL -- "-$pid" 2>/dev/null   # anything the command left behind still holding the pipe
  trap - INT TERM HUP
}

# Reject unknown ids before running anything.
for want in "$@"; do
  rows | cut -f1 | grep -qxF -- "$want" || { echo "run-capture: unknown id: $want" >&2; exit 2; }
done

mkdir -p captures
while IFS=$'\t' read -r id srcs cmd; do
  if [ $# -gt 0 ]; then
    hit=0; for want in "$@"; do [ "$want" = "$id" ] && hit=1; done
    [ $hit -eq 1 ] || continue
  fi
  out=captures/$id.txt
  ./lab.sh down   # every capture boots a fresh lab
  if [ "$srcs" != "-" ]; then
    IFS=',' read -ra files <<< "$srcs"
    for f in "${files[@]}"; do
      [ -f "$f" ] || { echo "run-capture: $id: source not found: $f" >&2; exit 2; }
    done
  fi
  {
    if [ "$srcs" != "-" ]; then
      IFS=',' read -ra files <<< "$srcs"
      for f in "${files[@]}"; do
        echo "# src $f $(sha256sum "$f" | cut -d' ' -f1)"
      done
    fi
    echo "# cmd $cmd"
    run_bounded "$cmd" 2>&1 | sed "s/$ESC\[[0-9;?]*[A-Za-z]//g" | tr -d '\000-\010\013\014\016-\037'
  } > "$out" || exit 2
  echo "captured $id"
done < <(rows)
