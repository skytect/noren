# Shared by the spike scripts
cd "$(dirname "$0")"
gui() { sudo launchctl asuser 501 sudo -u ivan "$@"; }
dock() { gui ./spikectl dock "$@"; }
sapp() { gui ./spikectl app "$@"; }
say() { echo "== $(date +%T.%N | cut -c1-12) $*"; }
start_app() { gui bash -c "./spike-app $* 2>app.log &"; sleep 2; }
centre() { dock info "$1" | sed -E 's/.*bounds=([-0-9.]+),([-0-9.]+) ([0-9.]+)x([0-9.]+).*/\1 \2 \3 \4/' | awk '{print int($1+$3/2), int($2+$4/2)}'; }
