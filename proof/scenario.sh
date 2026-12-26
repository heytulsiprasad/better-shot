#!/bin/bash
# What a person does with recordings, in the real app: a GIF of an area while the rest of the screen is dark, the time and the
# menu while it runs, clicks and shortcuts in a finished film, and a film from elsewhere with its sound and its sizes.
# Every step waits for what it should cause; `check` says so when that does not come.
. proof/lib.sh
defaults write com.apple.dock autohide -bool true; killall Dock
swiftc -O proof/media.swift -o "$WORK/media" & swiftc -O proof/pad.swift -o "$WORK/Pad" & swiftc -O proof/stage.swift -o "$WORK/Stage" & wait
"$WORK/Stage" "$PWD/Resources/Onboarding/coast.png" & STAGE_PID=$!
HARBOR="$HOME/Movies/Harbor.mov"; mkdir -p "$HOME/Movies"; "$WORK/media" make "$HARBOR"
WRONG=0

limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }                            # seconds, command
# The icon service of GitHub's Intel Macs never answers. Without it everyone gets a plain icon at once, file panels too
# (actions/runner-images 14751).
icons() {
  local agent="gui/$UID/com.apple.iconservices.iconservicesagent"
  limit 20 launchctl bootout "$agent"; limit 20 launchctl disable "$agent"
}
hotkey() { pref "bs_hotkey_$1" -data "$(printf '{"keyCode":%d,"modifiers":%d,"enabled":true}' "$2" "$3" | xxd -p | tr -d '\n')"; }
check() {                                                                      # what, then a test that gets some seconds to come true
  local what="$1" try; shift
  for try in $(seq 1 "${TRIES:-24}"); do "$@" && { note "ok     $what"; return 0; }; sleep 0.25; done
  WRONG=$((WRONG + 1)); note "WRONG  $what"; shot "wrong-$WRONG"; return 1
}
is() { [ "$(eval "$1")" = "$2" ]; }                                            # a command and its answer
section() { note "--- $1, after $((SECONDS - START)) s"; ui answers BetterShot || { alive; quit; launch 4; }; }
press() {                                                                      # a click in the middle of a control, once it is there
  local at try
  for try in $(seq 1 20); do at=$(ui ax center BetterShot "$1") && { ui click $at; sleep "${2:-0.4}"; return; }; sleep 0.4; done
  WRONG=$((WRONG + 1)); note "NOT FOUND: $1"; return 1
}
pick() {                                                                       # the same in the inspector, which scrolls
  local try at
  for try in $(seq 1 16); do
    at=$(ui ax center BetterShot "$1" | awk '{ print $2 }')
    [[ "$at" =~ ^[0-9]+$ ]] && [ "$at" -gt 150 ] && [ "$at" -lt 940 ] && { press "$1" "$2"; return; }
    ui move 270 600; if [[ "$at" =~ ^[0-9]+$ ]] && [ "$at" -le 150 ]; then ui scroll 0 60 "" 5; else ui scroll 0 -60 "" 5; fi
  done
  WRONG=$((WRONG + 1)); note "NOT FOUND IN THE INSPECTOR: $1"; return 1
}
tray() {                                                                       # macOS does not always say at once where the item is
  local x y w h try
  for try in $(seq 1 12); do
    read -r x y w h _ <<< "$(ui item BetterShot)"; [ "${x:-0}" -gt 200 ] || { sleep 0.5; continue; }
    TRAY=$((x + w / 2)); ui click $TRAY $((y + h / 2)); ui wait BetterShot 250 250 3000 420 > /dev/null && break
  done; sleep 0.5
}
menu() { shotrect "$1" $((TRAY - 190)) 0 380 "${2:-640}"; }                    # the open menu, with the menu bar above it
shows() { ui item BetterShot | grep -q "$1"; }
files() { ls "$SAVES" | grep -c "\.$1\$"; }
newest() { ls -t "$SAVES"/*."$1" | head -1; }
studio() { ui wait BetterShot 900 600 "${1:-9000}" 1900 && { sleep 0.8; ui place BetterShot 60 40 1720 1000 > /dev/null; sleep 0.6; }; }
inspector() { shotrect "$1" 60 40 420 1000; }
close() {                                                                      # an edited film asks first, after a moment
  local try; ui click 700 54; sleep 0.4; ui key 13 cmd                           # left of the message about the export
  for try in $(seq 1 12); do
    sleep 0.4; ui ax center BetterShot "Save and Close" > /dev/null && { press "Save and Close" 1; return; }
    ui wait BetterShot 900 600 1 1900 > /dev/null || return 0
  done
}
timer() { perl -MTime::HiRes=time -e 'printf "%.1f", time - $ARGV[0]' "${1:-0}"; }
large() { ui windows | awk '$5 >= 400 && $6 >= 200' | wc -l | tr -d ' '; }     # windows of every app, because macOS draws the file panels
more() { [ "$(large)" -gt "$1" ]; }
sizes() { press Resolution 0.6; ui windows BetterShot | awk '$2 >= 101 { menu = 1 } END { exit !menu }' || press Original 0.6; }
area() {                                                                       # Video or GIF, from the bar
  ui key 23 cmd,shift; ui wait BetterShot 500 100 > /dev/null; sleep 0.5       # ⇧⌘5 Recording Options
  press "$1"; shot "$2"; press "Area - drag to select the region to record" 0.8
}

more_films() { [ "$(files mp4)" -gt "$1" ]; }
icons > "$OUT/icons.txt" 2>&1
for name in Invoice Notes Plan; do echo "$name" > "$HOME/Desktop/$name.txt"; done
fresh
pref ApplePersistenceIgnoreState -bool true; pref NSQuitAlwaysKeepsWindows -bool false
hotkey 41 15 6144; hotkey 45 5 6144; hotkey 201 14 6144                        # ⌃⌥R Stop, ⌃⌥G Record Area as GIF, ⌃⌥E Export
pref afterCapture.recording.save -bool true; pref bs_openEditorAfterRecording -bool true
pref bs_darkenAroundRecordingArea -bool true; pref bs_hideDesktopIconsWhileRecording -bool true; pref bs_recordingCaptureKeystrokes -bool true
note "screen: $(ui size)"; note "made: $("$WORK/media" info "$HARBOR")"
launch 4; START=$SECONDS

# Opens a film, edits it, and closes it, again and again. Whenever the app goes away, its crash report is kept.
CRASHES=0; ROUNDS=0; WITH_EXPORT=$(cat proof/variant)
reports() { ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -c BetterShot; }
pref afterCapture.recording.save -bool false
END=$((SECONDS + 1020))
while [ $SECONDS -lt $END ]; do
  ROUNDS=$((ROUNDS + 1)); had=$(reports)
  if [ "$WITH_EXPORT" = record ]; then
    area Video "bar"; ui key 36; TRIES=40 check "it records ($ROUNDS)" shows "recording, 00:0"; sleep 1; ui key 15 ctrl,opt
  else
    open -a "$APP" "$HARBOR"
  fi
  studio 12000 || { note "NO STUDIO in round $ROUNDS"; shot "no-studio-$ROUNDS"; }
  press Effects 0.3; pick Mono 0.3
  if [ "$WITH_EXPORT" != plain ]; then
    n=$(files mp4); ui key 14 ctrl,opt; sleep 0.8; press "30 fps" 0.3; ui key 36; TRIES=200 check "exported ($ROUNDS)" more_films "$n"
  fi
  close; sleep 0.5
  if ! ui answers BetterShot || ! kill -0 "$APP_PID" 2>/dev/null; then
    CRASHES=$((CRASHES + 1)); note "GONE in round $ROUNDS"
    for try in $(seq 1 60); do [ "$(reports)" -gt "$had" ] && break; sleep 0.5; done; sleep 1
    cp ~/Library/Logs/DiagnosticReports/BetterShot* "$OUT/" 2>/dev/null; quit; launch 4
  fi
done
note "$CRASHES of $ROUNDS rounds ended with a crash"
