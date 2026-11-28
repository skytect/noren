#!/bin/bash
# S4: a spike window shown elsewhere and smaller through its transform (the live overview's
# mechanism), first from where it is, then from mostly off the screen's right edge.
set -uo pipefail
source "$(dirname "$0")/lib.sh"
case $1 in
on)
  start_app 2 titled
  read -r under top < <(sapp ids)
  dock transform $top 0.5 300 300; say "spike 1 at half size, top-left 300,300"
  dock move 1790 600 $under >/dev/null; dock transform $under 0.5 450 300; say "spike 0 parked at x=1790, shown at half size at 450,300" ;;
off)
  read -r under top < <(sapp ids); dock transform $top reset; dock transform $under reset; sapp quit ;;
esac
