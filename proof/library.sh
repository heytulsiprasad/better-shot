#!/bin/bash
# library.sh <stock 0.5.9 app>: an install of 0.3.7 with 2,261 captures meets the merged app, which uses its new features on it.
# Then the stock 0.5.9 opens the same library, and the merged app once more. Counts the files after each step.
. proof/lib.sh
NEW="$APP"; STOCK="$1"; WRONG=0
swiftc -O proof/gen.swift -o "$WORK/gen" || exit 1
defaults write com.apple.dock autohide -bool true; killall Dock
hotkey() { pref "bs_hotkey_$1" -data "$(printf '{"keyCode":%d,"modifiers":%d,"enabled":true}' "$2" "$3" | xxd -p | tr -d '\n')"; }
entries() { python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$LIBRARY/history.json"; }
count() {                                                    # what, then the expected originals, saved files, and history entries
  local got; got="$(ls "$LIBRARY" | grep -c '\.png$') $(ls "$SAVES" | wc -l | tr -d ' ') $(entries)"
  printf '%-52s originals %5d   save folder %5d   history entries %5d\n' "$1" $got | tee -a "$OUT/counts.txt"
  [ "$got" = "$2 $3 $4" ] || { WRONG=$((WRONG + 1)); echo "   WRONG, expected $2 $3 $4" | tee -a "$OUT/counts.txt"; }
}
capture() { ui move 500 500; ui key 20 cmd,shift; note "$1: card after $(ui wait BetterShot 100 100) ms"; sleep 1; shotrect "card-${2:-merged}" 1440 680 480 400; sleep 1.5; }   # the pointer is far from the card
newest() { ls -t "$SAVES" | head -1; }
newer() { local try; for try in $(seq 1 80); do [ "$(ls "$SAVES" | wc -l)" -gt "$1" ] && return; sleep 0.25; done; note "NO NEW FILE IN THE SAVE FOLDER"; }
open_second() {                                              # ⌘⇧H, the second card, Return: the capture before the newest one
  ui key 4 cmd,shift; ui wait BetterShot 1900 200 > /dev/null; sleep 2; ui key 124; ui key 124; sleep 0.5; [ -n "$1" ] && shot "$1"
  ui key 36; note "editor after $(ui wait BetterShot 700 500 15000) ms"; sleep 3
}
close() { ui key 13 cmd; ui gone BetterShot 700 500 5000 > /dev/null || { note "THE WINDOW STAYS OPEN"; shot "still-open-$SECONDS"; }; }

"$WORK/gen" "$LIBRARY" "$SAVES" 2261; defaults delete com.bettershot.app 2>/dev/null; pref bs_defaultBeautifierConfig -data 7b7d
count "0.3.7 library" 2261 2261 2261
quit; launch 12; shot 1-first-start; count "after the first start of the merged app" 2261 2261 2261; quit
defaults read com.bettershot.app > "$OUT/preferences.txt" 2>&1
pref bs_releaseNotesSeenVersion 99.0.0; pref bs_showCaptureBarAtLaunch -bool false; pref includeAppWindowsInCaptures -bool true
pref ApplePersistenceIgnoreState -bool true; pref bs_overlayDismissDelay -float 3
pref afterCapture.recording.save -bool true
hotkey 60 4 768; hotkey 10 5 768; hotkey 45 5 6144; hotkey 41 15 6144     # ⌘⇧H History, ⌘⇧G Media Gallery, ⌃⌥G Record Area as GIF, ⌃⌥R Stop

launch 5
capture "first new capture"; count "after one new capture" 2262 2262 2262
SAVED=$(ls "$SAVES" | wc -l)
open_second 2-history-bar
read -r x y w h <<< "$(ui windows BetterShot | awk '$5 >= 700 && $6 >= 500 { print $3, $4, $5, $6; exit }')"; cx=$((x + w / 2 + 120)); cy=$((y + h / 2))
ui key 46; ui drag $((cx - 160)) $((cy - 60)) $((cx + 60)) $((cy - 60)); sleep 0.3                          # M: highlighter
ui key 4; ui ax press BetterShot "Black Out"; sleep 0.3; ui drag $((cx - 160)) $((cy + 10)) $((cx + 20)) $((cy + 50)); sleep 0.3
ui key 4; ui key 0; sleep 0.3; ui ax press BetterShot Double; ui drag $((cx - 160)) $((cy + 90)) $((cx + 120)) $((cy + 90)); sleep 0.5
shot 3-old-capture-edited; ui key 1 cmd; sleep 4; shot 4-saved; close
count "after an edit of an old capture with the new tools" 2262 "$(ls "$SAVES" | wc -l | tr -d ' ')" 2262
note "the edit made $(($(ls "$SAVES" | wc -l) - SAVED)) new file(s) in the save folder: $(newest)"
SAVED=$(ls "$SAVES" | wc -l)
ui key 5 ctrl,opt; sleep 1.5; ui drag 500 300 1000 640; sleep 0.4; ui key 36; sleep 4; ui key 15 ctrl,opt; newer "$SAVED"; sleep 3
shot 5-gif; note "the recording: $(newest)"
count "after a GIF recording" 2262 "$(ls "$SAVES" | wc -l | tr -d ' ')" "$(entries)"
# The studio asks whether to keep the project of a new recording.
ui windows BetterShot | awk '$5 >= 700 && $6 >= 500 { f = 1 } END { exit !f }' && { ui key 13 cmd; sleep 1.5; ui ax press BetterShot "Save and Close" > /dev/null; ui gone BetterShot 700 500 8000 > /dev/null || { note "THE STUDIO STAYS OPEN"; shot studio-open; }; }
ORIGINALS=$(ls "$LIBRARY" | grep -c '\.png$'); FILES=$(ls "$SAVES" | wc -l | tr -d ' '); LIST=$(entries)
ui key 5 cmd,shift; note "gallery after $(ui wait BetterShot 900 600 30000) ms"; sleep 4; shot 6-gallery
quit; launch 5; count "after the next start" "$ORIGINALS" "$FILES" "$LIST"; quit

APP="$STOCK"; launch 6; capture "stock 0.5.9 on this library" stock
count "stock 0.5.9 takes one more" $((ORIGINALS + 1)) "$(ls "$SAVES" | wc -l | tr -d ' ')" $((LIST + 1))
ui key 4 cmd,shift; ui wait BetterShot 1900 200 > /dev/null; sleep 2; shot 7-stock-history-bar; ui key 53; sleep 1; alive; quit

FILES=$(ls "$SAVES" | wc -l | tr -d ' ')
APP="$NEW"; launch 6; count "the merged app again" $((ORIGINALS + 1)) "$FILES" $((LIST + 1))
ui key 4 cmd,shift; ui wait BetterShot 1900 200 > /dev/null; sleep 2; shot 8-history-bar; ui key 53; sleep 1
alive; note "$WRONG steps went wrong"
[ "$WRONG" = 0 ]
