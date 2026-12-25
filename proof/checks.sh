#!/bin/bash
# The two opt-in checks of this branch that need a real screen, its offline checks, and a count of right answers on the captured pages.
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "runs only on a throwaway GitHub machine"; exit 1; }
status=0; mkdir -p evidence/checks; export BETTERSHOT_DERIVED_DATA=dd
for check in SELECTOR=1 SCROLL_CAPTURE=1 SCROLL_CAPTURE=1 SELECTOR=offline; do   # scrolling twice, because a pause can come at any moment
  number=$((${number:-0} + 1))
  env "BETTERSHOT_CHECK_$check" bash Tests/run-exports.sh 2>&1 | tee "evidence/checks/$number-$check.txt"
  [ "${PIPESTATUS[0]}" = 0 ] || { status=1; echo "::error::The live check $check failed"; }
done
cp .build/editor-snapshots/*.png evidence/checks/
objects=()
for object in dd/Build/Intermediates.noindex/BetterShot.build/Debug/BetterShot.build/Objects-normal/"$(uname -m)"/*.o; do
  [[ "$object" == */BetterShotApp.o ]] || objects+=("$object")
done
swiftc -O -parse-as-library -module-cache-path .build/ExportCheckModules -I dd/Build/Products/Debug proof/shifts.swift "${objects[@]}" \
  dd/Build/Products/Debug/DockProgress.o -o "$RUNNER_TEMP/shifts" && "$RUNNER_TEMP/shifts" evidence/scrolling | tee evidence/checks/shifts.txt
exit $status
