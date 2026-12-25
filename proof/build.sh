#!/bin/bash
# Builds the app with optimized code, as people get it. The live checks link against the same objects in dd.
set -euo pipefail
make generate
# A build on these machines sometimes stops without a word, so it gets a second try.
for try in 1 2; do
  xcodebuild -quiet -project BetterShot.xcodeproj -scheme BetterShot -configuration Debug -derivedDataPath dd SWIFT_OPTIMIZATION_LEVEL=-O \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= COMPILER_INDEX_STORE_ENABLE=NO ENABLE_TESTABILITY=YES build > build.log 2>&1 & pid=$!
  for tick in $(seq 1 180); do sleep 5; kill -0 $pid 2>/dev/null || break; done
  if ! kill -0 $pid 2>/dev/null; then
    wait $pid || { grep -E "error:|warning: unre" build.log | sort -u | head -40; tail -20 build.log; exit 1; }
    echo "[$(date +%H:%M:%S)] built"; exit 0
  fi
  echo "::warning::Build try $try still runs after 15 minutes"; pkill -P $pid || true; kill $pid || true; sleep 5
done
exit 1
