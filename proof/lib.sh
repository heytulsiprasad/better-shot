# Helpers for proof/scenario.sh. They reset the app's data, so they refuse to run on a person's Mac.
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "proof/lib.sh runs only on a throwaway GitHub machine"; exit 1; }
APP="${APP:-$PWD/dd/Build/Products/Debug/BetterShot.app}"; OUT="$PWD/evidence"; WORK="$(mktemp -d)"; mkdir -p "$OUT"
LIBRARY="$HOME/Library/Application Support/BetterShot"; SAVES="$HOME/Pictures/BetterShot"
swiftc -O proof/ui.swift -o "$WORK/ui" && clang -dynamiclib -fobjc-arc -framework AppKit proof/icon.m -o "$WORK/icon.dylib" || exit 1
# On a Retina display these Macs draw so slowly that a drag still runs on the screen when its events are out.
ui() { "$WORK/ui" "$@"; local code=$?; [ "${STAGE:-}" = retina ] && [ "$1" = drag ] && sleep 2; return $code; }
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
quit() { [ -n "${APP_PID:-}" ] && { kill "$APP_PID" 2>/dev/null; wait "$APP_PID" 2>/dev/null; APP_PID=""; sleep 1; }; return 0; }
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
# The desktop picture, and a look whether it is there: the Dock that shows it has only just started. A photo is full of detail, a plain desktop is not.
wallpaper() {
  local try; for try in 1 2 3 4 5 6; do
    ui wallpaper "$PWD/Resources/Onboarding/coast.png"; sleep 1.5
    screencapture -x -R 60,700,300,200 "$WORK/look.png"; sips -Z 300 "$WORK/look.png" > /dev/null
    [ "$(wc -c < "$WORK/look.png")" -gt 80000 ] && { note "desktop picture after $try"; return; }
  done; note "NO DESKTOP PICTURE"
}
shot() { screencapture -x "$OUT/$1.png"; }                       # the whole screen
shotrect() { screencapture -x -R "$2,$3,$4,$5" "$OUT/$1.png"; }  # name x y width height
# name seconds, starts in the background. This can stop the screen of a Mac without a graphics card for more than 10 s, so it
# waits until a small picture is quick again.
film() {
  FILM="$1"; if [ "${STAGE:-}" = retina ]; then sleep 0 & else screencapture -v -V "$2" -x "$WORK/$FILM.mov" & fi; FILM_PID=$!; sleep 2
  local try; [ "${STAGE:-}" = retina ] || for try in $(seq 1 12); do perl -e 'alarm 1; exec @ARGV' screencapture -x -R 0,0,60,60 "$WORK/look.png" 2> /dev/null && break; done
  [ "${try:-1}" = 1 ] || note "the screen answers again after $try looks"
}
cut() { wait "$FILM_PID"; avconvert --source "$WORK/$FILM.mov" --output "$OUT/$FILM.mp4" --preset Preset1280x720 --replace >/dev/null || cp "$WORK/$FILM.mov" "$OUT/"; }
trap 'quit; [ -n "${PAD_PID:-}" ] && kill "$PAD_PID" 2>/dev/null' EXIT
