#!/bin/bash
# Counts flashes in noren's niri build: opens 4 swatch windows on each of two workspaces, then
# records the screen (record) and noren's placements (the trace log) while it switches workspaces
# SWITCHES times and slides the columns SLIDES times, and analyzes the result (analyze.py).
# Run it in the logged-in user's session (Screen Recording granted to the shell running it),
# with noren running. Usage: run.sh OUT-DIR [SWITCHES 50] [SLIDES 50]
# Environment: NOREN, the noren executable (default: noren on PATH); PAUSE, seconds between
# actions (default 1.5).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$1
switches=${2:-50}
slides=${3:-50}
noren=${NOREN:-noren}
pause=${PAUSE:-1.5}
mkdir -p "$out"
cd "$out"
swiftc -O -swift-version 6 "$here/record/main.swift" "$here/palette.swift" -o record
swiftc -O -swift-version 6 "$here/swatch/main.swift" "$here/palette.swift" -o swatch

pids=()
cleanup() { kill "${pids[@]}" 2>/dev/null || true; }
trap cleanup EXIT

log stream --level debug --style ndjson \
  --predicate 'subsystem == "local.noren" AND category == "trace"' > trace.ndjson &
pids+=($!)
"$noren" focus-workspace 1
sleep 1
./swatch 0 4 & pids+=($!)
sleep 3
"$noren" focus-workspace 2
sleep 1
./swatch 4 4 & pids+=($!)
sleep 3
"$noren" focus-workspace 1
sleep 2

seconds=$(python3 -c "print(int(($switches + $slides + 2) * $pause + 5))")
./record "$seconds" > record.log &
recorder=$!
sleep 2
: > actions.log
act() {
  echo "$1 $(python3 -c 'import time; print(f"{time.time():.4f}")') ${*:2}" >> actions.log
  "$noren" "${@:2}"
  sleep "$pause"
}
for i in $(seq 1 "$switches"); do
  act switch focus-workspace $((i % 2 == 1 ? 2 : 1))
done
act switch focus-workspace 1
for i in $(seq 1 "$slides"); do
  if (( (i - 1) % 6 < 3 )); then act slide focus-column-right; else act slide focus-column-left; fi
done
wait "$recorder"
python3 "$here/analyze.py" . | tee report.txt
