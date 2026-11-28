#!/bin/bash
# S2: a window at system alpha 0 with the ignore-events tag, at rest. Spike windows only.
set -uo pipefail
cd "$(dirname "$0")"
gui() { sudo launchctl asuser 501 sudo -u ivan "$@"; }
dock() { gui ./spikectl dock "$@"; }
sapp() { gui ./spikectl app "$@"; }
say() { echo "== $(date +%T.%N | cut -c1-12) $*"; }

front=$(gui ./spikectl app frontmost 2>/dev/null || true)
gui bash -c "./spike-app 2 2>app.log &"
sleep 1.5
read -r under top < <(sapp ids)
front=$(sapp frontmost)
say "ids under=$under top=$top; frontmost before: $front"
frame=$(dock info "$top"); say "$frame"
# centre of the shared slot, in window-server coordinates
read -r x y w h < <(echo "$frame" | sed -E 's/.*bounds=([-0-9.]+),([-0-9.]+) ([0-9.]+)x([0-9.]+).*/\1 \2 \3 \4/')
cx=$((x + w / 2)); cy=$((y + h / 2))

say "visible: hit from dock / from app"; dock hit $cx $cy; sapp hit $cx $cy
say "hide top"; dock hide "$top"; dock info "$top"
say "hidden: hit from dock / from app"; dock hit $cx $cy; sapp hit $cx $cy
sapp occl
say "alpha 0 only (no tag): hit"; dock tag 0 "$top"; dock hit $cx $cy; dock tag 1 "$top"
say "app orders front, makes key, activates (Cmd-Tab's effect)"
sapp front; dock info "$top"; sapp activate; sleep 0.3; dock info "$top"; dock hit $cx $cy
sapp refront "${front%% *}"
say "app toggles its own ignoresMouseEvents 1 then 0"
sapp ignore 1 1; sapp ignore 1 0; dock info "$top"; dock hit $cx $cy
say "app sets its own alpha 1"; sapp appalpha 1 1; dock hit $cx $cy
say "real click at the slot"; sapp click $cx $cy; sleep 0.3
sapp refront "${front%% *}"
say "window list as other apps read it"; sapp cgl
say "show top"; dock show "$top"; dock hit $cx $cy
sleep 0.3; sapp occl
sapp quit
sleep 0.5
say "app log"; cat app.log
