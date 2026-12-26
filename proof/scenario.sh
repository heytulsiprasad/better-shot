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
options() {                                                                    # ⌃⌥E, until the export options are there
  local try look
  for try in 1 2 3; do
    ui key 14 ctrl,opt; for look in $(seq 1 20); do ui ax center BetterShot "Export Options" > /dev/null && { sleep 0.4; return; }; sleep 0.25; done
    note "NO EXPORT OPTIONS after press $try"; shot "no-options-$SECONDS"
  done; WRONG=$((WRONG + 1))
}
menu_is_open() { ui windows BetterShot | awk '$2 >= 101 { menu = 1 } END { exit !menu }'; }
sizes() {                                                                      # opens the list of sizes
  local name look
  for name in Resolution Original Resolution; do
    press "$name" 0.3; for look in $(seq 1 12); do menu_is_open && { sleep 0.4; return; }; sleep 0.25; done
  done; WRONG=$((WRONG + 1)); note "NO SIZES"
}
size() {                                                                       # types it, and waits until the list is closed
  local look; ui type "$1"; sleep 0.6; ui key 36
  for look in $(seq 1 24); do menu_is_open || { sleep 0.4; return; }; sleep 0.25; done; WRONG=$((WRONG + 1)); note "THE SIZES STAY OPEN"
}
area() {                                                                       # Video or GIF, from the bar
  ui key 23 cmd,shift; ui wait BetterShot 500 100 > /dev/null; sleep 0.5       # ⇧⌘5 Recording Options
  press "$1"; shot "$2"; press "Area - drag to select the region to record" 0.8
}

icons > "$OUT/icons.txt" 2>&1
for name in Invoice Notes Plan; do echo "$name" > "$HOME/Desktop/$name.txt"; done
fresh
pref ApplePersistenceIgnoreState -bool true; pref NSQuitAlwaysKeepsWindows -bool false
hotkey 41 15 6144; hotkey 45 5 6144; hotkey 201 14 6144                        # ⌃⌥R Stop, ⌃⌥G Record Area as GIF, ⌃⌥E Export
pref afterCapture.recording.save -bool true; pref bs_openEditorAfterRecording -bool true
pref bs_darkenAroundRecordingArea -bool true; pref bs_hideDesktopIconsWhileRecording -bool true; pref bs_recordingCaptureKeystrokes -bool true
note "screen: $(ui size)"; note "made: $("$WORK/media" info "$HARBOR")"
launch 4; START=$SECONDS

section "1 a GIF of an area"
pad 640 400 640 380
area GIF 1-bar-gif; ui drag 600 360 1320 820; sleep 0.3; shot 1-area; ui key 36
check "the menu bar shows the time" shows "recording, 00:0"
ui type "Hello"; check "letters go to the app that is recorded, without a click" is 'cat "$WORK/pad.txt"' "Hello"
press "Start over" 0.8; press Cancel 0.6; ui type " again"; check "also after a question that ends with Cancel" is 'cat "$WORK/pad.txt"' "Hello again"
press "Start over" 0.8; shot 1-start-over; press "Start Over" 1; check "it starts over" shows "recording, 00:0"
ui type ", Mac"; check "and letters go there after Start Over" is 'cat "$WORK/pad.txt"' "Hello again, Mac"
ui click 760 520; ui key 0 cmd; sleep 0.4; ui click 1000 600; sleep 0.3; shot 1-recording
ui key 15 ctrl,opt; STOP=$(timer)
note "the editor of a GIF recording opens after $(studio) ms, while the GIF is made"; shot 1-gif-progress; close
TRIES=160 check "the GIF is in the save folder, and nothing else" is 'echo "$(files gif) $(ls "$SAVES" | wc -l | tr -d " ")"' "1 1"
note "$(timer "$STOP") s after the stop: $("$WORK/media" info "$(newest gif)")"; shot 1-gif-card; cp "$(newest gif)" "$OUT/1-recording.gif"

section "2 the shortcut for a GIF, the menu, and Discard"
film 2-recording 48      # until the menu has been open twice, also on a slow Mac
ui key 5 ctrl,opt; sleep 1; ui key 36; check "it records the same area again" shows "recording, 00:0"
tray; menu 2-menu-recording; press Pause 0.6; check "the menu bar says that it is paused" shows "recording paused"
tray; menu 2-menu-paused; press Discard 0.8; shot 2-discard; press Discard 0.6
check "nothing is recorded any more" is 'ui item BetterShot | grep -c recording' 0
check "and nothing was saved" is 'ls "$SAVES" | wc -l | tr -d " "' 1; cut

section "3 a film with clicks and shortcuts"
pref afterCapture.recording.save -bool false
area Video 3-bar-video; ui key 36; check "it records" shows "recording, 00:0"
for round in 1 2; do ui click 760 520; ui key 40 cmd,shift; sleep 0.7; ui click 1080 620; sleep 0.7; done
ui key 15 ctrl,opt; note "the film opens after $(studio) ms"
press Cursor; pick Filled; pick Large; inspector 3-click-looks
press Effects; pick Light; inspector 3-caption-looks; ui key 49; sleep 1.2; ui key 49; sleep 0.3; shot 3-studio
options; press "30 fps"; ui key 36; EXPORT=$(timer); sleep 0.8; shot 3-export-progress
TRIES=240 check "the finished film is in the save folder" is 'files mp4' 1
note "$(timer "$EXPORT") s for the export: $("$WORK/media" info "$(newest mp4)")"; shot 3-exported; cp "$(newest mp4)" "$OUT/3-film.mp4"
close

section "4 a film from elsewhere"
BEFORE=$(shasum "$HARBOR"); tray; menu 4-menu; WINDOWS=$(large); press "Open Video…" 0
check "macOS asks for a file" more "$WINDOWS"; sleep 0.8; shot 4-panel
ui key 5 cmd,shift; sleep 1; ui type "$HARBOR"; sleep 0.6; ui key 36; sleep 0.8; ui key 36
note "the chosen film opens after $(studio 15000) ms"
press Effects; pick Mono; inspector 4-sound; shot 4-studio
options; sizes; shot 4-sizes; size 1440; shot 4-size-chosen
press GIF 1.5; shot 4-export-gif; ui key 36
TRIES=160 check "the GIF of the film is in the save folder" is 'files gif' 2; shot 4-gif-exported
note "$("$WORK/media" info "$(newest gif)")"; cp "$(newest gif)" "$OUT/4-harbor.gif"
[ "$BEFORE" = "$(shasum "$HARBOR")" ] && note "the chosen file is untouched"

section "5 the bar that opens with BetterShot"
quit; pref bs_showCaptureBarAtLaunch -bool true; launch 4; ui click 760 740; ui key 0 cmd; ui key 51   # below the Finder window that shows the exported file
press "Recording options" 0.8; shot 5-bar; press "Display - record the whole screen" 0.8; check "it records" shows "recording, 00:0"
ui type "Hi"; check "letters go to the app in front" is 'cat "$WORK/pad.txt"' "Hi"; shot 5-recording
press "Discard recording" 0.8; press Discard 0.8; ui type " there"; check "and after Discard" is 'cat "$WORK/pad.txt"' "Hi there"

section "6 Escape during the countdown"
# The app before has the front again while it counts, so this key does not arrive in BetterShot.
quit; pref bs_showCaptureBarAtLaunch -bool false; pref recordingStartDelaySeconds -int 3; launch 4; ui click 760 740
area Video 6-bar; ui key 36; sleep 1.2; shot 6-countdown; note "while it counts: $(ui front)"; ui key 53; sleep 4.5
check "Escape stops the countdown, and nothing is recorded" is 'ui item BetterShot | grep -c recording' 0; shot 6-after-escape
area Video 6-bar-again; ui key 36; check "without Escape, it records" shows "recording, 00:0"
press "Discard recording" 0.8; press Discard 0.8; check "and Discard ends it" is 'ui item BetterShot | grep -c recording' 0

ui windows > "$OUT/windows.txt"; ui ax tree BetterShot 14 > "$OUT/tree.txt"; kill $STAGE_PID
alive; note "$WRONG steps went wrong, $((SECONDS - START)) seconds"
[ "$WRONG" = 0 ]
