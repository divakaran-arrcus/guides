#!/usr/bin/env bash
# run-capture.sh — run rows of captures.tsv and write captures/<id>.txt. Runs beside Docker, like lab.sh.
# usage: [JOBS=n] ./run-capture.sh [id ...]        (no ids = every row)
#
# Each capture file is:
#   # src <file> <sha256>     one line per source listed in the row
#   # cmd <command>
#   <combined stdout+stderr of the command>
# ANSI escape sequences, then control bytes other than \t \n \r, are removed. The command's exit status
# is ignored: check.sh decides whether a capture is good.
# JOBS (1-6, default 1) runs that many labs side by side, in slots 0..n-1. One lab is about 15 containers.
set -u
cd "$(dirname "$0")" || exit 2

TSV=captures.tsv
ESC=$(printf '\033')
TIMEOUT=${CAP_TIMEOUT:-180}   # seconds per capture, so a hung lab cannot stall a run
JOBS=${JOBS:-1}
case $JOBS in [1-6]) ;; *) echo "run-capture: JOBS must be 1-6" >&2; exit 2 ;; esac

rows() { grep -v -e '^#' -e '^[[:space:]]*$' "$TSV"; }
for want in "$@"; do
  rows | cut -f1 | grep -qxF -- "$want" || { echo "run-capture: unknown id: $want" >&2; exit 2; }
done
[ $# -gt 0 ] || set -- $(rows | cut -f1)

if [ "$JOBS" -gt 1 ]; then
  pids=(); rc=0
  trap 'kill ${pids[@]+"${pids[@]}"} 2>/dev/null; wait; exit 130' INT TERM
  for ((j = 0; j < JOBS; j++)); do
    ids=(); k=0
    for id in "$@"; do [ $((k % JOBS)) -eq $j ] && ids+=("$id"); k=$((k + 1)); done
    [ ${#ids[@]} -gt 0 ] || continue
    LAB_SLOT=$j JOBS=1 ./run-capture.sh "${ids[@]}" & pids+=($!)
  done
  for p in "${pids[@]}"; do wait "$p" || rc=1; done
  exit $rc
fi

cleanup() { ./lab.sh down; ./lab.sh check-clean || exit 1; }
trap cleanup EXIT
trap 'exit 130' INT TERM

mkdir -p captures
for want in "$@"; do
  IFS=$'\t' read -r id srcs cmd < <(rows | awk -F'\t' -v i="$want" '$1==i')
  out=captures/$id.txt
  ./lab.sh down   # every capture boots a fresh lab
  IFS=',' read -ra files <<< "$srcs"
  for f in "${files[@]}"; do
    [ -f "$f" ] || { echo "run-capture: $id: source not found: $f" >&2; exit 2; }
  done
  {
    for f in "${files[@]}"; do echo "# src $f $(sha256sum "$f" | cut -d' ' -f1)"; done
    echo "# cmd $cmd"
    timeout -k 5 "$TIMEOUT" bash -c "$cmd" < /dev/null 2>&1 | sed "s/$ESC\[[0-9;?]*[A-Za-z]//g" | tr -d '\000-\010\013\014\016-\037'
  } > "$out.tmp" && mv "$out.tmp" "$out" || exit 2
  echo "captured $id"
done
