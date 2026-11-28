#!/bin/bash
# S2 on an unlocked screen. Step "click": a real click through a hidden spike window, and what the
# app thinks of its occlusion. Step "restart-before": hide the top window and leave it so (a shot
# follows). Step "restart-after": once the Dock restarted, show and quit.
set -uo pipefail
source "$(dirname "$0")/lib.sh"
case $1 in
click)
  start_app 2
  read -r under top < <(sapp ids); front=$(sapp frontmost); read -r cx cy < <(centre $top)
  say "front before: $front; chain visible: $(dock chain $cx $cy)"
  sleep 0.3; sapp occl
  dock hide $top; sleep 0.3; say "hidden; occlusion: $(sapp occl); chain: $(dock chain $cx $cy)"
  sapp click $cx $cy; sleep 0.3; sapp refront "${front%% *}"
  say "clicks the app got:"; grep click app.log
  sapp quit ;;
restart-before)
  start_app 2
  read -r under top < <(sapp ids); dock hide $top; say "top $top hidden" ;;
restart-after)
  read -r under top < <(sapp ids); say "after restart: $(dock info $top)"; sapp quit ;;
esac
