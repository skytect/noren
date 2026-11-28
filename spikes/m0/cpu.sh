#!/bin/bash
# CPU of WindowServer and the app with 30 spike windows redrawing at 60 Hz: shown, hidden by
# system alpha, and gone. 4 s each.
set -uo pipefail
source "$(dirname "$0")/lib.sh"
cpu() { top -l 5 -s 1 -stats pid,command,cpu -pid "$(pgrep -x WindowServer)" -pid "${1:-1}" | awk '/^ *[0-9]+ /{print $2, $3}' | tail -2 | tr '\n' ' '; }
start_app 30 anim
ids=$(sapp ids); app=$(pgrep -n spike-app)
say "shown: $(cpu $app)  occlusion: $(sapp occl | cut -c1-40)"
dock hide $ids >/dev/null
say "hidden: $(cpu $app)  occlusion: $(sapp occl | cut -c1-40)"
sapp quit >/dev/null; sleep 1
say "gone: $(cpu)"
