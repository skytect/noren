#!/bin/bash
# The flash count's run, inside the machine under test: opens 4 swatch windows on each of two
# workspaces, then records the screen (record) and noren's placements (the trace log) while it
# switches workspaces SWITCHES times and slides the columns SLIDES times, into OUT. `record` and
# `swatch` are built into bin/ beside it with swiftc unless they are there already (remote.sh
# builds them on the host). Needs noren running, the logged-in user's session, and Screen Recording for the
# process that runs it. analyze.py reads OUT afterwards.
# Usage: run.sh OUT [SWITCHES 50] [SLIDES 50]
# Environment: NOREN, the noren executable (default: noren on PATH); PAUSE, seconds between
# actions (default 1.5).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$1
switches=${2:-50}
slides=${3:-50}
noren=${NOREN:-noren}
pause=${PAUSE:-1.5}
for tool in record swatch; do
  [ -x "$here/bin/$tool" ] || {
    mkdir -p "$here/bin"
    swiftc -O -swift-version 6 "$here/$tool/main.swift" "$here/palette.swift" -o "$here/bin/$tool"
  }
done
mkdir -p "$out"
cd "$out"

pids=()
cleanup() { kill "${pids[@]}" 2>/dev/null || true; }
trap cleanup EXIT
now() { perl -MTime::HiRes=time -e 'printf "%.4f\n", time'; }

log stream --level debug --style ndjson \
  --predicate 'subsystem == "local.noren" AND category == "trace"' >trace.ndjson &
pids+=($!)
"$noren" focus-workspace 1
sleep 1
"$here/bin/swatch" 0 4 &
pids+=($!)
sleep 3
"$noren" focus-workspace 2
sleep 1
"$here/bin/swatch" 4 4 &
pids+=($!)
sleep 3
"$noren" focus-workspace 1
sleep 2

seconds=$(awk "BEGIN { print int(($switches + $slides + 2) * $pause + 5) }")
# Through launchd in the GUI session, as the guest's `shot` does: a capture whose responsible
# process is an ssh session asks for approval on every capture
# A submitted job is kept alive: it sleeps once record ends, or launchd would start it again, and
# the next record would empty its log before it is read
launchctl remove local.noren.flash-record 2>/dev/null || true
launchctl submit -l local.noren.flash-record -- /bin/sh -c \
  "'$here/bin/record' $seconds >'$PWD/record.log' 2>'$PWD/record.err'; exec sleep 86400"
# ScreenCaptureKit can take a minute to start in a fresh session: act only once it records
for _ in $(seq 1 240); do
  grep -q '^start' record.log 2>/dev/null && break
  sleep 0.5
done
if ! grep -q '^start' record.log; then
  echo "record never started: $(cat record.err)" >&2
  launchctl remove local.noren.flash-record
  exit 1
fi
started=$(date +%s)
sleep 1
: >actions.log
act() {
  echo "$1 $(now) ${*:2}" >>actions.log
  "$noren" "${@:2}"
  sleep "$pause"
}
for i in $(seq 1 "$switches"); do
  act switch focus-workspace $((i % 2 == 1 ? 2 : 1))
done
act switch focus-workspace 1
for i in $(seq 1 "$slides"); do
  if (((i - 1) % 6 < 3)); then act slide focus-column-right; else act slide focus-column-left; fi
done
left=$((started + seconds + 2 - $(date +%s)))
if ((left > 0)); then sleep "$left"; fi
launchctl remove local.noren.flash-record
