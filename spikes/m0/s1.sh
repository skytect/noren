#!/bin/bash
# S1: where a server-side move (SLSMoveWindowWithGroup) can put a spike window, and whether it
# stays: off every display, below the built-in, and across into the display above it.
set -uo pipefail
cd "$(dirname "$0")"
gui() { sudo launchctl asuser 501 sudo -u ivan "$@"; }
dock() { gui ./spikectl dock "$@"; }
sapp() { gui ./spikectl app "$@"; }
say() { echo "== $(date +%T.%N | cut -c1-12) $*"; }
gui bash -c "./spike-app 2 ${1:-} 2>app.log &"
sleep 2
read -r under top < <(sapp ids)
home=$(dock info $top | sed -E 's/.*bounds=([-0-9.]+),([-0-9.]+) .*/\1 \2/')
for target in "-10000 400" "1700 400" "400 5000" "400 -10000" "400 -80" "1700 -1200"; do
  say "move to $target"; dock move $target $top | sed 's/^/  now   /'
  sleep 2; echo "  2 s   $(dock info $top)"; echo "  appkit $(sapp frames | sed -n 2p)"
done
dock move $home $top >/dev/null
sapp quit >/dev/null
grep moved app.log
