#!/bin/bash
# Builds the M0 spikes on a Mac: the Dock payload (arm64e, as the Dock is), the app and the ctl.
set -euo pipefail
cd "$(dirname "$0")"
clang -arch arm64e -O2 -fobjc-arc -Wall -Werror -shared -o spike-payload.dylib spike-payload.m \
  -framework Foundation -framework CoreGraphics -framework AppKit
swiftc -O -o spike-app SpikeApp.swift
swiftc -O -o spikectl spikectl.swift
swiftc -O -o lockq lockq.swift
swiftc -O -o s5 s5.swift
