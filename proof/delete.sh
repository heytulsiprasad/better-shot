#!/bin/bash
# delete.sh <label> <app> : does every way to the Trash in the history bar ask its question, and does the app still answer after it?
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "runs only on a throwaway GitHub machine"; exit 1; }
label="$1"; app="$2"; out="$PWD/evidence/$label"; work="$(mktemp -d)"; mkdir -p "$out"
lib="$HOME/Library/Application Support/BetterShot"; saves="$HOME/Pictures/BetterShot"
swiftc -O proof/gen.swift -o "$work/gen" & swiftc -O proof/ui.swift -o "$work/ui" & clang -dynamiclib -fobjc-arc -framework AppKit proof/icon.m -o "$work/icon.dylib" & wait
ui() { "$work/ui" "$@"; }
note() { echo "$*" | tee -a "$out/notes.txt"; }
shot() { screencapture -x "$out/$1.png"; }
pref() { defaults write com.bettershot.app "$@"; }
"$work/gen" "$lib" "$saves" 40
pref bs_onboardingSeenVersion -int 2; pref bs_releaseNotesSeenVersion 99.0.0; pref bs_showCaptureBarAtLaunch -bool false
pref includeAppWindowsInCaptures -bool true
files() { ls "$lib" | grep -c '\.png$'; }
start() { DYLD_INSERT_LIBRARIES="$work/icon.dylib" "$app/Contents/MacOS/BetterShot" >> "$out/app.log" 2>&1 & pid=$!; sleep 4; }
bar() { ui key 4 cmd,shift; ui wait BetterShot 1900 200 3000 > /dev/null; sleep 1; }
by_key() { ui key 124; sleep 0.2; ui key 124; sleep 0.2; ui key 51; }
by_button() { ui move 300 140; sleep 0.4; ui click 374 97; }
by_menu() { ui right 490 140; sleep 0.8; ui type m; sleep 0.3; ui key 36; }
try() {
  local ms; bar; "by_$1"; ms=$(ui wait BetterShot 200 90 4000 900); note "$1: question after $ms ms, front: $(ui front)"
  case "$ms" in not*) sample "$pid" 2 -file "$out/$1-stuck.txt" > /dev/null 2>&1; shot "$1-stuck"; kill -9 "$pid"; wait "$pid" 2>/dev/null; start; return;; esac
  sleep 0.7; shot "$1-question"; ui windows BetterShot | sed 's/^/    /' | tee -a "$out/notes.txt"
  ui key 53; note "    Escape: question gone after $(ui gone BetterShot 200 90 2000 900) ms, bar $(ui wait BetterShot 1900 200 300) ms, $(files) captures"; sleep 0.5
  "by_$1"; ui wait BetterShot 200 90 4000 900 > /dev/null; sleep 0.5; ui ax press BetterShot "Move to Trash"; sleep 1.5; shot "$1-after"
  note "    Move to Trash: $(files) captures, bar $(ui wait BetterShot 1900 200 300) ms"
  ui key 53; note "    Escape: bar gone after $(ui gone BetterShot 1900 200 2000) ms"; sleep 0.5
}
note "== $label, $(files) captures"
start
screencapture -v -V 40 -x "$work/film.mov" & film=$!; sleep 1
for way in key button menu; do try "$way"; done
wait "$film"; avconvert --source "$work/film.mov" --output "$out/film.mp4" --preset Preset1280x720 --replace > /dev/null
log show --last 3m --style compact --predicate 'process == "BetterShot" AND messageType >= 16' 2>/dev/null | tail -80 > "$out/faults.txt"
kill "$pid"; exit 0
# icon.m answers every icon request now
