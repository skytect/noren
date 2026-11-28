#!/bin/bash
# S2: a window at system alpha 0 with the ignore-events tag, at rest. Spike windows only.
# The window a click would reach is asked of the window server (SLSFindWindowAndOwner); with the
# screen locked, under the lock's shield.
set -uo pipefail
cd "$(dirname "$0")"
gui() { sudo launchctl asuser 501 sudo -u ivan "$@"; }
dock() { gui ./spikectl dock "$@"; }
sapp() { gui ./spikectl app "$@"; }
say() { echo "== $(date +%T.%N | cut -c1-12) $*"; }

gui bash -c "./spike-app 2 2>app.log &"
sleep 1.5
read -r under top < <(sapp ids)
front=$(sapp frontmost)
apid=$(pgrep -n spike-app)
say "ids under=$under top=$top; frontmost before: $front"
frame=$(dock info "$top"); say "$frame"
read -r x y w h < <(echo "$frame" | sed -E 's/.*bounds=([-0-9.]+),([-0-9.]+) ([0-9.]+)x([0-9.]+).*/\1 \2 \3 \4/')
cx=$((x + w / 2)); cy=$((y + h / 2))
first=$(dock hit $cx $cy | sed -E 's/.*window=([0-9]+).*/\1/')
shield=""; [ "$first" != "$top" ] && shield=$first
say "topmost at the slot: $first (shield: ${shield:-none})"
hit() { echo "  chain at slot: $(dock chain $cx $cy)   (app pid $apid)"; }

say "visible (expect top=$top)"; hit
say "hide top: tag + alpha 0 (expect under=$under)"; dock hide "$top"; dock info "$top"; hit
say "alpha 0, no tag"; dock tag 0 "$top"; hit; dock tag 1 "$top"
say "tag, alpha 1"; dock alpha 1 "$top"; hit; dock alpha 0 "$top"
say "occlusion as the app sees it"; sapp occl
say "app: orderFrontRegardless"; sapp front; dock info "$top"; hit
say "app: activate + makeKeyAndOrderFront (Cmd-Tab's effect)"; sapp activate; sleep 0.3; dock info "$top"; hit
sapp refront "${front%% *}"
say "app: ignoresMouseEvents 1 then 0"; sapp ignore 1 1; sapp ignore 1 0; dock info "$top"; hit
say "app: alphaValue 1"; sapp appalpha 1 1; dock info "$top"; hit
say "window list as other apps read it"; sapp cgl | tr '\n' ' '; echo
