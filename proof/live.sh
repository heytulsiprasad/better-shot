#!/bin/bash
# live.sh <label> <app> : a 0.3.7 install with 2,261 captures meets this build. Counts the files after each step.
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "runs only on a throwaway GitHub machine"; exit 1; }
label="$1"; app="$2"; out="$PWD/evidence/$label"; work="$(mktemp -d)"; mkdir -p "$out"
lib="$HOME/Library/Application Support/BetterShot"; saves="$HOME/Pictures/BetterShot"
swiftc -O proof/gen.swift -o "$work/gen" && swiftc -O proof/ui.swift -o "$work/ui" || exit 1
ui() { "$work/ui" "$@"; }
"$work/gen" "$lib" "$saves" 2261
defaults write com.bettershot.app bs_defaultBeautifierConfig -data 7b7d
count() {
  printf '%-24s originals %5d   base images %5d   saved copies %5d   history entries %5d\n' "$1" \
    "$(ls "$lib" | grep -c '\.png$')" "$(ls "$lib/bases" | wc -l)" "$(ls "$saves" | wc -l)" \
    "$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$lib/history.json")" | tee -a "$out/counts.txt"
}
launch() { "$app/Contents/MacOS/BetterShot" >> "$out/app.log" 2>&1 & pid=$!; sleep "$1"; }
quit() { kill "$pid"; wait "$pid" 2>/dev/null; sleep 1; }
ui size | tee "$out/screen.txt"; read -r width height bar scale < "$out/screen.txt"
count "before the first start"
launch 12; screencapture -x "$out/1-first-start.png"; count "after the first start"; quit
defaults read com.bettershot.app > "$out/preferences.txt" 2>&1
defaults write com.bettershot.app bs_releaseNotesSeenVersion 99.0.0
defaults write com.bettershot.app bs_showCaptureBarAtLaunch -bool false
# The app hides its own panels from every capture. Without this they are missing in the pictures and the film.
defaults write com.bettershot.app includeAppWindowsInCaptures -bool true
screencapture -v -V 24 -x "$work/film.mov" & film=$!
launch 5; count "after the second start"
ui key 20 cmd,shift; sleep 4; screencapture -x "$out/2-first-capture.png"; count "after one new capture"
if [ "$label" = head ]; then
  ui key 4 cmd,shift; sleep 1.6; screencapture -x "$out/3-history.png"
  ui move $((22 + 88 + 190)) $((bar + 110)); sleep 0.8; screencapture -x "$out/4-hover.png"
  ui scroll -45 0; sleep 1; screencapture -x "$out/5-scrolled.png"
  ui click $((width / 2 - 200)) $((bar + 110)); sleep 3; screencapture -x "$out/6-after-click.png"
fi
wait "$film"; avconvert --source "$work/film.mov" --output "$out/film.mp4" --preset Preset1280x720 --replace > /dev/null || cp "$work/film.mov" "$out/"
quit; launch 5; count "after the third start"; quit; ls -la "$out"
