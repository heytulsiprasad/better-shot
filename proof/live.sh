#!/bin/bash
# live.sh <label> <app> : a 0.3.7 install with 2,261 captures starts this build. Counts files before and after.
label="$1"; app="$2"; out="$PWD/evidence/$label"; mkdir -p "$out"
lib="$HOME/Library/Application Support/BetterShot"; saves="$HOME/Pictures/BetterShot"
rm -rf "$lib" "$saves"; defaults delete com.bettershot.app 2>/dev/null
swiftc -O proof/gen.swift -o /tmp/gen && swiftc -O proof/ui.swift -o /tmp/ui || exit 1
/tmp/gen "$lib" "$saves" 2261
defaults write com.bettershot.app bs_defaultBeautifierConfig -data 7b7d
count() {
  printf '%-22s originals %5d   base images %5d   saved copies %5d   history entries %5d\n' "$1" \
    "$(ls "$lib" | grep -c '\.png$')" "$(ls "$lib/bases" | wc -l)" "$(ls "$saves" | wc -l)" \
    "$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$lib/history.json")" | tee -a "$out/counts.txt"
}
launch() { "$app/Contents/MacOS/BetterShot" >> "$out/app.log" 2>&1 & pid=$!; sleep "$1"; }
quit() { kill "$pid"; wait "$pid" 2>/dev/null; sleep 1; }
/tmp/ui size | tee "$out/screen.txt"; read -r width height bar scale < "$out/screen.txt"
count "before the first start"
launch 15; screencapture -x "$out/1-first-start.png"; count "after the first start"; quit
defaults read com.bettershot.app > "$out/preferences.txt" 2>&1
defaults write com.bettershot.app bs_releaseNotesSeenVersion 99.0.0
launch 8; count "after the second start"
if [ "$label" = head ]; then
  screencapture -v -V 17 -x "$out/history.mov" & video=$!
  sleep 2; /tmp/ui key 4 cmd,shift; sleep 1.6; screencapture -x "$out/2-history.png"
  /tmp/ui move $((22 + 88 + 190)) $((bar + 110)); sleep 0.8; screencapture -x "$out/3-hover.png"
  /tmp/ui scroll -45 0; sleep 1; screencapture -x "$out/4-scrolled.png"
  /tmp/ui move $((width / 2 - 200)) $((bar + 110)); sleep 0.5
  /tmp/ui click $((width / 2 - 200)) $((bar + 110)); sleep 3; screencapture -x "$out/5-after-click.png"
  /tmp/ui key 4 cmd,shift; sleep 1.4; /tmp/ui key 53; sleep 1; screencapture -x "$out/6-closed.png"
  wait "$video"; ls -la "$out"
fi
quit; count "at the end"
