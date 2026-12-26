# Helpers for proof/scenario.sh. They reset the app's data, so they refuse to run on a person's Mac.
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "proof/lib.sh runs only on a throwaway GitHub machine"; exit 1; }
APP="${APP:-$PWD/dd/Build/Products/Debug/BetterShot.app}"; OUT="$PWD/evidence"; WORK="$(mktemp -d)"; mkdir -p "$OUT"
LIBRARY="$HOME/Library/Application Support/BetterShot"; SAVES="$HOME/Pictures/BetterShot"
swiftc -O proof/ui.swift -o "$WORK/ui" && clang -dynamiclib -fobjc-arc -framework AppKit proof/icon.m -o "$WORK/icon.dylib" || exit 1
# On a Retina display these Macs draw so slowly that a drag still runs on the screen when its events are out.
# Nothing here may wait for ever: macOS sometimes gives no answer to a screenshot, and an app that hangs answers nothing.
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }              # seconds, command
ui() { limit 90 "$WORK/ui" "$@"; local code=$?; [ $code -lt 128 ] || note "NO ANSWER within 90 s: ui $*"; [ "${STAGE:-}" = retina ] && [ "$1" = drag ] && sleep 2; return $code; }
note() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$OUT/notes.txt"; }
pref() { defaults write com.bettershot.app "$@"; }
# A set-up install without a first-run guide, release notes, or capture bar. More settings: pref <key> -bool true
fresh() {
  quit
  local folder
  for folder in "$LIBRARY" "$SAVES"; do [ -e "$folder" ] && mv "$folder" "$(mktemp -d)/"; done
  mkdir -p "$SAVES"
  defaults delete com.bettershot.app 2>/dev/null
  pref bs_onboardingSeenVersion -int 2; pref bs_releaseNotesSeenVersion 99.0.0; pref bs_showCaptureBarAtLaunch -bool false
  pref bs_saveDirectory "$SAVES"; pref afterCapture.screenshot.save -bool true
  # The app hides its own panels from every capture. Without this they are missing in the pictures and films too.
  pref includeAppWindowsInCaptures -bool true
}
launch() {
  # Without the icon the first alert stops the app for ever on these machines; see icon.m.
  local before try; before=$(grep -c "Event tap registered" "$OUT/app.log" 2>/dev/null)
  DYLD_INSERT_LIBRARIES="$WORK/icon.dylib" "$APP/Contents/MacOS/BetterShot" >> "$OUT/app.log" 2>&1 & APP_PID=$!
  sleep "${1:-5}"
  for try in $(seq 1 40); do [ "$(grep -c "Event tap registered" "$OUT/app.log")" -gt "${before:-0}" ] && break; sleep 0.25; done
  [ "$try" -lt 40 ] || note "THE APP TAKES NO SHORTCUTS: $(grep BetterShot: "$OUT/app.log" | tail -1)"
  kill -0 $APP_PID 2>/dev/null || note "THE APP DID NOT STAY OPEN"
}
quit() {
  [ -n "${APP_PID:-}" ] || return 0
  local try; kill "$APP_PID" 2>/dev/null; for try in $(seq 1 80); do kill -0 "$APP_PID" 2>/dev/null || break; sleep 0.25; done
  if kill -0 "$APP_PID" 2>/dev/null; then
    WRONG=$((${WRONG:-0} + 1)); note "THE APP DOES NOT END"; limit 30 sample "$APP_PID" 2 -file "$OUT/stuck-$SECONDS.txt" > /dev/null 2>&1; kill -9 "$APP_PID"
  fi
  wait "$APP_PID" 2>/dev/null; APP_PID=""; sleep 1
}
alive() {
  kill -0 "$APP_PID" 2>/dev/null && ui answers BetterShot && { note "app still running: yes"; return; }
  WRONG=$((${WRONG:-0} + 1)); failed=1
  if kill -0 "$APP_PID" 2>/dev/null; then                             # or macOS still writes the report of a crash
    note "THE APP IS STUCK OR CRASHED, see stuck.txt"; sample "$APP_PID" 2 -file "$OUT/stuck.txt" > /dev/null 2>&1; sleep 10
  else
    note "THE APP CRASHED"
  fi
  cp ~/Library/Logs/DiagnosticReports/BetterShot* "$OUT/" 2>/dev/null
}
# Another app in front, for keys and clicks that must not reach BetterShot, and for files to drag: see pad.swift.
# pad <x> <y> <width> <height> [file]... ; what was typed there is in $WORK/pad.txt
pad() {
  [ -x "$WORK/Pad" ] || swiftc -O proof/pad.swift -o "$WORK/Pad" || return 1
  "$WORK/Pad" "$WORK/pad.txt" "$@" >> "$OUT/pad.log" 2>&1 & PAD_PID=$!
  note "pad after $(ui wait Pad 100 100) ms, $(ui front)"
}
shot() { limit 40 screencapture -x "$OUT/$1.png" || note "NO PICTURE within 40 s: $1"; }                       # the whole screen
shotrect() { limit 40 screencapture -x -R "$2,$3,$4,$5" "$OUT/$1.png" || note "NO PICTURE within 40 s: $1"; }  # name x y width height
film() { FILM="$1"; if [ "${STAGE:-}" = retina ]; then sleep 0 & else screencapture -v -V "$2" -x "$WORK/$FILM.mov" & fi; FILM_PID=$!; sleep 2; }  # name seconds, starts in the background
cut() { wait "$FILM_PID"; avconvert --source "$WORK/$FILM.mov" --output "$OUT/$FILM.mp4" --preset Preset1280x720 --replace >/dev/null || cp "$WORK/$FILM.mov" "$OUT/"; }
trap 'quit; [ -n "${PAD_PID:-}" ] && kill "$PAD_PID" 2>/dev/null' EXIT
