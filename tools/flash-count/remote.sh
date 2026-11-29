#!/bin/bash
# The flash count from outside: builds `record` and `swatch` on HOST (a Mac with Swift), copies
# them and run.sh into the VM HOST reaches with `~/vm/vm ssh`, runs it there in the logged-in
# user's session with the noren of the VM kit (~/noren-vm), brings the logs back to OUT and
# writes OUT/report.txt (analyze.py). noren must be running in the VM.
# Usage: remote.sh HOST OUT [COUNT 50]   (COUNT switches and COUNT slides)
set -euo pipefail
host=$1
out=$2
count=${3:-50}
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
work=$(ssh "$host" 'mkdir -p ~/tmp && mktemp -d ~/tmp/flash-count.XXXX')
# $work is the host's own path, meant to expand here
# shellcheck disable=SC2029
tar -cf - -C "$here" palette.swift record swatch run.sh | ssh "$host" "tar -xf - -C $work"
# This script reaches the host on stdin: each ssh into the VM in it reads /dev/null, or it would
# swallow the lines after it
ssh "$host" bash -s -- "$work" "$count" <<'REMOTE' >"$out/run.tar"
set -euo pipefail
work=$1
count=$2
trap 'rm -rf "$work"' EXIT
cd "$work"
export PATH=/usr/bin:/bin:$PATH
mkdir -p kit/bin && cp run.sh kit/
swiftc -O -swift-version 6 record/main.swift palette.swift -o kit/bin/record >&2
swiftc -O -swift-version 6 swatch/main.swift palette.swift -o kit/bin/swatch >&2
vm=~/vm/vm
tar -cf - -C kit . | "$vm" ssh 'rm -rf ~/noren-vm/flash-count && mkdir -p ~/noren-vm/flash-count && tar -xf - -C ~/noren-vm/flash-count' >&2
"$vm" ssh "sudo launchctl asuser \$(id -u) sudo -u \$(id -un) env NOREN=\$HOME/noren-vm/Noren.app/Contents/MacOS/noren ~/noren-vm/flash-count/run.sh ~/noren-vm/flash-count/out $count $count" </dev/null >&2
"$vm" ssh 'tar -cf - -C ~/noren-vm/flash-count/out .' </dev/null
REMOTE
tar -xf "$out/run.tar" -C "$out" && rm "$out/run.tar"
python3 "$here/analyze.py" "$out" | tee "$out/report.txt"
