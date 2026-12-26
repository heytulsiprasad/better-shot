#!/bin/bash
# export.sh <stock 0.5.9 app>: does ⌃⌥E open the export options each time, also right after the film was playing? In 0.5.9 and in the merged app.
. proof/lib.sh
NEW="$APP"; defaults write com.apple.dock autohide -bool true; killall Dock; sleep 3
hotkey() { pref "bs_hotkey_$1" -data "$(printf '{"keyCode":%d,"modifiers":%d,"enabled":true}' "$2" "$3" | xxd -p | tr -d '\n')"; }
recording() { local try; for try in $(seq 1 300); do ui ax tree BetterShot | grep -q 'Stop and save recording, [0-9:]*[1-9] ' && return; sleep 0.2; done; note "NOT RECORDING"; }
panels() { ui windows BetterShot | awk '$5 >= 200 && $5 <= 700 && $6 >= 150' | wc -l | tr -d ' '; }
rounds() {                                                                    # version, app
  local which=$1 good=0 late=0 i try before; APP="$2"; fresh
  hotkey 40 0 6144; hotkey 41 15 6144; hotkey 201 14 6144; pref bs_openEditorAfterRecording -bool true; pref recordingClickEffect -string filled
  launch 5; ui key 0 ctrl,opt; ui wait BetterShot 1900 1000 6000 > /dev/null; sleep 0.8; ui drag 500 300 1000 640; sleep 0.5; ui key 36; recording; sleep 5; ui key 15 ctrl,opt
  note "$which: the film opens after $(ui wait BetterShot 900 600 20000 1900) ms"; sleep 2; ui place BetterShot 60 40 1720 1000 > /dev/null; sleep 1; ui click 700 54; sleep 1
  ui windows BetterShot > "$OUT/$which-windows.txt"; before=$(panels)
  for i in $(seq 1 30); do
    if [ $((i % 3)) != 0 ]; then ui key 49; sleep 1.2; ui key 49; sleep "0.$((i * 7 % 10))"; fi      # play and pause, but not each time
    ui key 14 ctrl,opt; for try in $(seq 1 30); do [ "$(panels)" -gt "$before" ] && break; sleep 0.2; done
    if [ "$(panels)" -gt "$before" ]; then good=$((good + 1)); [ "$try" -gt 10 ] && { late=$((late + 1)); note "$which, round $i: open after $try looks"; }
      [ "$i" = 1 ] && shot "$which-open"; sleep 0.6; [ "$(panels)" -gt "$before" ] || note "$which, round $i: IT CLOSED BY ITSELF"
      ui ax press BetterShot "Cancel" > /dev/null || ui key 53; for try in $(seq 1 20); do [ "$(panels)" -le "$before" ] && break; sleep 0.2; done; sleep 0.3
      ui wait BetterShot 900 600 10 1900 > /dev/null || { note "$which, round $i: the editor is gone"; break; }
    else note "$which, round $i: NOTHING AFTER THE KEY, $(ui front)"; shot "$which-nothing-$i"; ui ax tree BetterShot 14 > "$OUT/$which-nothing-$i.txt"; ui click 700 54; sleep 0.5; fi
  done
  note "$which: the options opened in $good of $i rounds, $late of them late"; alive; ui key 13 cmd; sleep 1; quit
}
rounds "0.5.9" "$1"; rounds "0.5.90" "$NEW"
