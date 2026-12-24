#!/bin/bash
# The two opt-in checks of this branch that need a real screen, against the objects of the app after the fix.
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "runs only on a throwaway GitHub machine"; exit 1; }
status=0; mkdir -p evidence/checks; export BETTERSHOT_DERIVED_DATA=dd
for check in SELECTOR SCROLL_CAPTURE; do
  env "BETTERSHOT_CHECK_$check=1" bash Tests/run-exports.sh 2>&1 | tee "evidence/checks/$check.txt"
  [ "${PIPESTATUS[0]}" = 0 ] || { status=1; echo "::error::The live check $check failed"; }
done
cp .build/editor-snapshots/*.png evidence/checks/
exit $status
