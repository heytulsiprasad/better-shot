#!/bin/bash
# Only a measurement: how long the canvas changes of the image editor take for a long capture.
. proof/lib.sh
swiftc -O proof/measure.swift -o "$WORK/measure" || exit 1
mkdir "$WORK/pictures"
for round in 1 2; do note "round $round"; "$WORK/measure" "$WORK/pictures" | tee -a "$OUT/measure.txt"; done
sysctl -n machdep.cpu.brand_string hw.ncpu
