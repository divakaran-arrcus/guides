#!/bin/bash
# check.sh — match captures/<id>.txt against expect.tsv (inside the scapy-lab container).
# usage: ./check.sh [id ...]              (no ids = every id in expect.tsv)
# Prints PASS <id> or FAIL <id>: <reason> per id; exits 1 on any miss.
# A capture containing a Python traceback fails unless one of its expect rows starts with ^Traceback.
# A capture containing a kit error (a line starting lab.sh:, run-capture:, wait-converged: or
# bg-wait:, or a vtysh "% Unknown command")
# fails unless one of its expect rows starts with ^lab\.sh:.
# Regexes are POSIX ERE and see only the capture body, never the # src / # cmd header.
set -u
cd "$(dirname "$0")" || exit 2

TSV=expect.tsv
exp() { grep -v -e '^#' -e '^[[:space:]]*$' "$TSV"; }

if [ $# -eq 0 ]; then
  ids=()  # bash 3.2 (macOS) has no mapfile
  while IFS= read -r id; do ids+=("$id"); done < <(exp | cut -f1 | awk '!seen[$0]++')
else
  ids=("$@")
fi

rc=0
for id in ${ids[@]+"${ids[@]}"}; do
  f=captures/$id.txt
  if [ ! -f "$f" ]; then echo "FAIL $id: no captures/$id.txt"; rc=1; continue; fi
  body=$(awk 'h && /^# (src|cmd) /{next} {h=0; print}' h=1 "$f")
  n=0; miss=0
  while IFS=$'\t' read -r eid re; do
    [ "$eid" = "$id" ] || continue
    n=$((n + 1))
    [ -n "$re" ] || { echo "FAIL $id: empty regex in $TSV"; miss=1; continue; }
    printf '%s\n' "$body" | grep -Eq -- "$re" || { echo "FAIL $id: missing /$re/"; miss=1; }
  done < <(exp)
  if [ $n -eq 0 ]; then echo "FAIL $id: no expectations in $TSV"; miss=1; fi
  # An unexpected traceback fails the capture. A capture whose lesson is the traceback says so
  # with an expect row starting ^Traceback.
  if printf '%s\n' "$body" | grep -q 'Traceback (most recent call last)' &&
     ! exp | awk -F'\t' -v id="$id" '$1==id && $2 ~ /^\^Traceback/{f=1} END{exit !f}'; then
    echo "FAIL $id: unexpected traceback (add a ^Traceback expect row if it is the lesson)"; miss=1
  fi
  # A kit error would otherwise pass as long as the shape-only rows still match.
  if printf '%s\n' "$body" | grep -Eq '^(lab\.sh|run-capture|wait-converged|bg-wait):|% Unknown command' &&
     ! exp | awk -F'\t' -v id="$id" '$1==id && $2 ~ /^\^lab\\\.sh:/{f=1} END{exit !f}'; then
    echo "FAIL $id: kit error in capture (add a ^lab\\.sh: expect row if it is the lesson)"; miss=1
  fi
  if [ $miss -eq 0 ]; then echo "PASS $id"; else rc=1; fi
done
exit $rc
