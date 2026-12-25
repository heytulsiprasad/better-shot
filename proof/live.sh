#!/bin/bash
# live.sh <label> <app> [stock app] : a 0.3.7 install with 2,261 captures meets this build. Counts the files after each step.
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "runs only on a throwaway GitHub machine"; exit 1; }
label="$1"; app="$2"; stock="${3:-}"; out="$PWD/evidence/$label"; work="$(mktemp -d)"; mkdir -p "$out"
lib="$HOME/Library/Application Support/BetterShot"; saves="$HOME/Pictures/BetterShot"
swiftc -O proof/gen.swift -o "$work/gen" && swiftc -O proof/ui.swift -o "$work/ui" || exit 1
clang -dynamiclib -fobjc-arc -framework AppKit proof/icon.m -o "$work/icon.dylib" || exit 1
ui() { "$work/ui" "$@"; }
note() { echo "$*" | tee -a "$out/notes.txt"; }
"$work/gen" "$lib" "$saves" 2261
pref() { defaults write com.bettershot.app "$@"; }
pref bs_defaultBeautifierConfig -data 7b7d
count() {
  printf '%-34s originals %5d   base images %5d   saved copies %5d   history entries %5d\n' "$1" \
    "$(ls "$lib" | grep -c '\.png$')" "$(ls "$lib/bases" | wc -l)" "$(ls "$saves" | wc -l)" \
    "$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$lib/history.json")" | tee -a "$out/counts.txt"
}
launch() { DYLD_INSERT_LIBRARIES="$work/icon.dylib" "$1/Contents/MacOS/BetterShot" >> "$out/app.log" 2>&1 & pid=$!; sleep "$2"; }
quit() { kill "$pid"; wait "$pid" 2>/dev/null; sleep 1; }
shot() { screencapture -x "$out/$1.png"; }
capture() { ui key 20 cmd,shift; note "$1: card after $(ui wait BetterShot 100 100) ms"; sleep 2; }
# ⌘⇧G opens Media Gallery (28 = its action number, 5 = G, 768 = command and shift). Its last line counts the captures.
gallery() { ui key 5 cmd,shift; note "gallery after $(ui wait BetterShot 900 600 30000) ms"; sleep 4; shot "$1"; }
ui size | tee "$out/screen.txt"; read -r width height bar scale < "$out/screen.txt"

count "0.3.7 library"
launch "$app" 12; shot 1-first-start; count "after the first start"; quit
defaults read com.bettershot.app > "$out/preferences.txt" 2>&1
pref bs_releaseNotesSeenVersion 99.0.0; pref bs_showCaptureBarAtLaunch -bool false
pref "bs_hotkey_$(cat proof/gallery-id)" -data "$(printf '{"keyCode":5,"modifiers":768,"enabled":true}' | xxd -p | tr -d '\n')"
# The app hides its own panels from every capture. Without this they are missing in the pictures and the film.
pref includeAppWindowsInCaptures -bool true

seconds=16; [ "$label" = head ] && seconds=38
launch "$app" 5
screencapture -v -V $seconds -x "$work/film.mov" & film=$!; sleep 1
capture "first new capture"; count "after one new capture"
if [ "$label" = head ]; then
  ui key 4 cmd,shift; note "history bar after $(ui wait BetterShot 1900 200) ms"; sleep 2; shot 2-history
  ui move 300 $((bar + 110)); sleep 1; shot 3-hover
  ui scroll -45 0; sleep 1; ui move 300 $((height / 2)); sleep 1; shot 4-scrolled
  ui key 53; note "bar closed after $(ui gone BetterShot 1900 200) ms"; sleep 1
  ui key 4 cmd,shift; ui wait BetterShot 1900 200 > /dev/null; sleep 1
  for press in 1 2 3 4; do ui key 124; sleep 0.3; done; shot 5-arrow-keys
  # Delete asks first. Escape in the question keeps the capture; the second time the capture goes to the Trash.
  ui key 51; note "delete question after $(ui wait BetterShot 200 90 5000 900) ms"; sleep 1; shot 6-delete-asks; ui key 53; sleep 1; count "after Delete, then Escape"
  ui key 51; ui wait BetterShot 200 90 5000 900 > /dev/null; ui ax press BetterShot "Move to Trash"; sleep 1.5; shot 7-after-the-trash; count "after Delete, then Move to Trash"
  ui key 53; ui gone BetterShot 1900 200 > /dev/null; sleep 1
fi
gallery 9-gallery
wait "$film"; avconvert --source "$work/film.mov" --output "$out/film.mp4" --preset Preset1280x720 --replace > /dev/null || cp "$work/film.mov" "$out/"
if [ "$label" = head ]; then                                                          # Return opens the chosen card
  quit; launch "$app" 5; ui key 4 cmd,shift; ui wait BetterShot 1900 200 > /dev/null; sleep 2
  ui key 124; ui key 124; sleep 0.5; ui key 36; note "editor after $(ui wait BetterShot 700 500 15000) ms"; sleep 4; shot 10-return-opens-the-editor
fi
quit; launch "$app" 5; count "after the next start"; quit
if [ -n "$stock" ]; then                                                              # the way back to an upstream build
  launch "$stock" 6; capture "stock 0.5.9 after this build"; count "back on stock 0.5.9, one more"; quit
fi
ls -la "$out"
