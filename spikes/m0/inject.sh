#!/bin/bash
# Puts this build's spike payload into the running Dock, under a fresh name (a dylib path loads
# once per Dock), and stops the loader at once so it does not follow the Dock into its next life.
set -euo pipefail
cd "$(dirname "$0")"
copy=$PWD/spike-payload-$(date +%s).dylib
cp spike-payload.dylib "$copy"
sudo /Applications/Noren.app/Contents/MacOS/noren-dock "$copy" > inject.log 2>&1 &
for _ in $(seq 1 40); do grep -q "Dock" inject.log && break; sleep 0.5; done
sudo pkill -f "noren-dock $copy" || true
cat inject.log
