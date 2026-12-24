#!/bin/bash
# escape.sh <label> <app> : does Escape close the area selector, and which app gets the keys?
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "runs only on a throwaway GitHub machine"; exit 1; }
label="$1"; app="$2"; out="$PWD/evidence/$label"; work="$(mktemp -d)"; mkdir -p "$out"
swiftc -O proof/ui.swift -o "$work/ui" || exit 1
ui() { "$work/ui" "$@"; }
note() { echo "$*" | tee -a "$out/notes.txt"; }
pref() { defaults write com.bettershot.app "$@"; }
pref bs_onboardingSeenVersion -int 2; pref bs_releaseNotesSeenVersion 99.0.0; pref bs_showCaptureBarAtLaunch -bool false
pref includeAppWindowsInCaptures -bool true
start() { "$app/Contents/MacOS/BetterShot" >> "$out/app.log" 2>&1 & pid=$!; sleep 4; }
stop() { kill "$pid"; wait "$pid" 2>/dev/null; sleep 1; }
# ⌘⇧4, then Escape. The selector covers the whole screen.
selector() {
  ui key 21 cmd,shift; local open; open=$(ui wait BetterShot 1900 1000 4000); sleep 1
  local before; before=$(ui front); ui key 53; local closed; closed=$(ui gone BetterShot 1900 1000 2500)
  note "$(printf '%-34s open %-16s %-34s Escape closed it: %-16s after it: %s' "$1" "$open" "$before" "$closed" "$(ui front)")"
  case "$closed" in not*) screencapture -x "$out/stuck-$2.png"; ui windows BetterShot | sed 's/^/    /' | tee -a "$out/notes.txt"
    ui click 960 500; sleep 0.3; ui key 53; note "    after a click, Escape closed it: $(ui gone BetterShot 1900 1000 2500)"; stop; start;; esac
}
note "== $label"
start; note "after the start: $(ui front)"
selector "first use" a; selector "second use" b
if [ "$label" = head ]; then
  ui key 4 cmd,shift; ui wait BetterShot 1900 200 3000 > /dev/null; sleep 1; note "history bar is open: $(ui front)"; ui key 53; sleep 1; note "history bar is closed: $(ui front)"
  selector "after the history bar was closed" c
  ui key 4 cmd,shift; ui wait BetterShot 1900 200 3000 > /dev/null; sleep 1
  selector "over the open history bar" d
  ui windows BetterShot | sed 's/^/    left: /' | tee -a "$out/notes.txt"; ui key 53; sleep 1
fi
ui key 20 cmd,shift; note "card after $(ui wait BetterShot 100 100 8000) ms"; sleep 1
selector "with a card on screen" e
stop
