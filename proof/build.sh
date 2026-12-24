#!/bin/bash
# Builds the app twice: apps/before has the selector as it was, apps/after as it is now. The live checks link against the second build in dd.
set -euo pipefail
SELECTOR=Sources/Capture/RegionSelectionOverlay.swift
build() {  # <label>. A build on these machines sometimes stops without a word, so it gets a second try.
  for try in 1 2; do
    xcodebuild -quiet -project BetterShot.xcodeproj -scheme BetterShot -configuration Debug -derivedDataPath dd \
      CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= COMPILER_INDEX_STORE_ENABLE=NO ENABLE_TESTABILITY=YES build > build.log 2>&1 & pid=$!
    for tick in $(seq 1 144); do sleep 5; kill -0 $pid 2>/dev/null || break; done
    if ! kill -0 $pid 2>/dev/null; then
      wait $pid || { grep -E "error:|warning: unre" build.log | sort -u | head -40; tail -20 build.log; return 1; }
      mkdir -p apps/$1 && ditto dd/Build/Products/Debug/BetterShot.app apps/$1/BetterShot.app
      echo "[$(date +%H:%M:%S)] built $1"; return 0
    fi
    echo "::warning::Build try $try still runs after 12 minutes"; pkill -P $pid || true; kill $pid || true; sleep 5
  done
  return 1
}
make generate
cp $SELECTOR "$RUNNER_TEMP/after.swift"
cp proof/before.swift $SELECTOR; build before
cp "$RUNNER_TEMP/after.swift" $SELECTOR; build after
