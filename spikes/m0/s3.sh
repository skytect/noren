#!/bin/bash
# S3: N spike windows moved together, one SLSTransactionMoveWindowWithGroup transaction per frame
# at 120 Hz, then what the app (AppKit) believes about its windows' frames.
set -uo pipefail
cd "$(dirname "$0")"
gui() { sudo launchctl asuser 501 sudo -u ivan "$@"; }
dock() { gui ./spikectl dock "$@"; }
sapp() { gui ./spikectl app "$@"; }
say() { echo "== $(date +%T.%N | cut -c1-12) $*"; }
n=${1:-10}
gui bash -c "./spike-app $((n + 1)) 2>app.log &"
sleep 2
ids=$(sapp ids | cut -d' ' -f2-)
say "windows: $ids"
for frames in 120 120; do say "bench $frames frames, 2 pt a frame"; dock bench $frames 2 $ids; done
say "one tmove of all by +40, server then AppKit"
set -- $ids
args=""; for w in "$@"; do read -r x y < <(dock info $w | sed -E 's/.*bounds=([-0-9.]+),([-0-9.]+) .*/\1 \2/'); args="$args $w $((x + 40)) $y"; done
dock tmove $args >/dev/null; sleep 0.2
dock info $1 $2; sapp frames | sed -n '2,3p'
say "AppKit's move notifications during all of it: $(grep -c moved app.log)"
grep moved app.log | tail -3
sapp quit >/dev/null
