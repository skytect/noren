#!/bin/bash
# S2, second half: after a Dock restart and a fresh spike payload, is the hidden window still
# hidden? Then show it and quit the app.
set -uo pipefail
cd "$(dirname "$0")"
gui() { sudo launchctl asuser 501 sudo -u ivan "$@"; }
dock() { gui ./spikectl dock "$@"; }
sapp() { gui ./spikectl app "$@"; }
read -r under top < <(sapp ids)
echo "== after Dock restart"; dock info "$top"
dock show "$top"; dock info "$top"
sapp quit; sleep 0.5; cat app.log
