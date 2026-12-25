#!/bin/bash
# What a person does with recordings, in the real app: a GIF of an area, the time and the menu while it runs, clicks and
# shortcuts in a finished film, desktop icons and notifications that stay out of it, a film from elsewhere with its sound and
# its sizes, and the keys of the bar. Every step waits for what it should cause; `check` says so when that does not come.
. proof/lib.sh
defaults write com.apple.dock autohide -bool true; killall Dock
ui wallpaper "$PWD/Resources/Onboarding/coast.png"
swiftc -O proof/media.swift -o "$WORK/media" & swiftc -O proof/pad.swift -o "$WORK/Pad" & wait
HARBOR="$HOME/Movies/Harbor.mov"; mkdir -p "$HOME/Movies"; "$WORK/media" make "$HARBOR" & MAKING=$!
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
not() { ! "$@"; }
section() { note "--- $1, after $((SECONDS - START)) s"; ui answers BetterShot || { alive; quit; launch 4; }; }
press() {                                                                      # a click in the middle of a control
  local at; at=$(ui ax center BetterShot "$1") || { note "NOT FOUND: $1"; return 1; }
  ui click $at; sleep "${2:-0.5}"
}
pick() {                                                                       # the same in the inspector, which scrolls
  local try at
  for try in $(seq 1 24); do
    at=$(ui ax center BetterShot "$1" | awk '{ print $2 }')
    [[ "$at" =~ ^[0-9]+$ ]] && [ "$at" -gt 150 ] && [ "$at" -lt 940 ] && { press "$1" "$2"; return; }
    ui move 270 600; if [[ "$at" =~ ^[0-9]+$ ]] && [ "$at" -le 150 ]; then ui scroll 0 60 "" 4; else ui scroll 0 -60 "" 4; fi; sleep 0.15
  done
  note "NOT FOUND IN THE INSPECTOR: $1"; return 1
}
item() { ui ax tree BetterShot 4 | grep 'AXMenuBarItem.*BetterShot' | tail -1; }  # the menu bar icon: its names, x y w h
tray() { local x y w h; read -r x y w h <<< "$(item | sed 's/.*\] //; s/[,x]/ /g')"; TRAY=$((x + w / 2)); ui click $TRAY $((y + h / 2)); sleep 0.8; }
menu() { shotrect "$1" $((TRAY - 190)) 0 380 "${2:-620}"; }                    # the open menu, with the menu bar above it
shows() { item | grep -q "$1"; }
files() { ls "$SAVES" | grep -c "\.$1\$"; }
newest() { ls -t "$SAVES"/*."$1" | head -1; }
studio() { ui windows BetterShot | awk '$5 >= 900 && $6 >= 600' | grep -q "$1"; }
arrange() { sleep 1; ui place BetterShot 60 40 1720 1000 > /dev/null; sleep 1; }
inspector() { shotrect "$1" 60 40 420 1000; }
large() { ui windows | awk '$5 >= 400 && $6 >= 200' | wc -l | tr -d ' '; }     # windows of every app, because macOS draws the file panels
more() { [ "$(large)" -gt "$1" ]; }

icons > "$OUT/icons.txt" 2>&1
for name in Invoice Notes Plan; do echo "$name" > "$HOME/Desktop/$name.txt"; done
fresh
pref ApplePersistenceIgnoreState -bool true; pref NSQuitAlwaysKeepsWindows -bool false
hotkey 14 1 6144; hotkey 41 15 6144; hotkey 45 5 6144                          # ⌃⌥S Settings, ⌃⌥R Stop, ⌃⌥G Record Area as GIF
pref afterCapture.recording.save -bool true; pref afterCapture.recording.openVideoEditor -bool false
pref bs_darkenAroundRecordingArea -bool true; pref bs_hideDesktopIconsWhileRecording -bool true; pref bs_hideNotificationsWhileRecording -bool true
note "screen: $(ui size)"; START=$SECONDS
launch 4

section "1 settings"
ui key 1 ctrl,opt; ui wait BetterShot 600 400 > /dev/null; sleep 0.8
read -r X Y W H <<< "$(ui windows BetterShot | awk '$5 >= 600 && $6 >= 400 { print $3, $4, $5, $6; exit }')"
press Recording; ui move $((X + W * 2 / 3)) $((Y + H * 2 / 3))
for page in "While Recording" "Clicks and Shortcuts"; do
  for try in $(seq 1 16); do
    at=$(ui ax center BetterShot "$page" | awk '{ print $2 }'); [ "${at:-0}" -lt $((Y + 130)) ] && break
    ui scroll 0 -45 "" 3; sleep 0.1
  done
  sleep 0.4; shotrect "1-settings-${page%% *}" "$X" "$Y" "$W" "$H"
done
ui key 13 cmd; sleep 0.4

section "2 a GIF of an area"
pad 640 400 640 380
ui key 23 cmd,shift; ui wait BetterShot 500 100 > /dev/null; sleep 0.8
press GIF; shot 2-bar-gif
press "Area - drag to select the region to record" 1
ui drag 600 360 1320 820; sleep 0.4; shot 2-area; ui key 36
check "the menu bar shows the time" shows "recording, 00:0"
sleep 1; ui click 760 520; ui type "Hello"; ui key 0 cmd; sleep 0.6; ui click 1000 600; sleep 0.4; shot 2-recording
tray; menu 2-menu-recording; press Pause 1.2; check "the menu bar says that it is paused" shows "recording paused"
item >> "$OUT/notes.txt"; tray; menu 2-menu-paused; press Resume 0.8; ui key 8 cmd; ui click 900 560; sleep 0.8
tray; press Stop 0
for look in 1 2 3 4; do sleep 0.35; shot "2-gif-progress-$look"; done
TRIES=120 check "the GIF is in the save folder, and nothing else" is 'echo "$(files gif) $(ls "$SAVES" | wc -l | tr -d " ")"' "1 1"
sleep 1; ui move 1800 960; sleep 1; shot 2-gif-card
cp "$(newest gif)" "$OUT/2-recording.gif"; note "$("$WORK/media" info "$OUT/2-recording.gif")"

section "3 the shortcut for a GIF, and Discard"
ui key 5 ctrl,opt; sleep 1.2; ui key 36; check "it records the same area again" shows "recording, 00:0"
sleep 1; tray; press Discard 1; shot 3-discard; press Discard 1
check "nothing is recorded any more" is 'item | grep -c "recording"' 0
check "and nothing was saved" is 'ls "$SAVES" | wc -l | tr -d " "' 1

section "4 a film with clicks and shortcuts"
pref includeAppWindowsInCaptures -bool false; pref afterCapture.recording.openVideoEditor -bool true; pref afterCapture.recording.save -bool false
shot 4-desktop-before
ui key 23 cmd,shift; ui wait BetterShot 500 100 > /dev/null; sleep 0.8
press Video 0.3; press "Display - record the whole screen" 0
check "it records" shows "recording, 00:0"
limit 5 osascript -e 'display notification "Lunch at one" with title "Calendar"' & sleep 1.2; shot 4-on-the-screen
for round in 1 2; do ui click 760 520; ui key 40 cmd,shift; sleep 0.8; ui click 1080 620; sleep 0.8; done
ui key 15 ctrl,opt; pref includeAppWindowsInCaptures -bool true
TRIES=80 check "the studio opens the film" studio "|"
arrange; press Cursor 0.8; pick Filled; pick Large; inspector 4-click-looks
press Effects 0.8; pick Light; inspector 4-caption-looks; shot 4-studio
press "Save the finished video to your Mac" 1; shot 4-export-film; press MP4; press "30 fps"; ui key 36
TRIES=360 check "the finished film is in the save folder" is 'files mp4' 1
sleep 1; shot 4-exported; cp "$(newest mp4)" "$OUT/4-film.mp4"; note "$("$WORK/media" info "$OUT/4-film.mp4")"
quit; launch 4

section "5 a film from elsewhere"
wait $MAKING; note "made: $("$WORK/media" info "$HARBOR")"; BEFORE=$(shasum "$HARBOR")
tray; menu 5-menu; WINDOWS=$(large); press "Open Video…" 0
check "macOS asks for a file" more "$WINDOWS"; sleep 1; shot 5-panel
ui key 5 cmd,shift; sleep 1.2; ui type "$HARBOR"; sleep 0.8; ui key 36; sleep 1; ui key 36
TRIES=60 check "the studio opens the film" studio Harbor
arrange; press Effects 1; pick "Mute system audio"; pick Mono; inspector 5-sound; shot 5-studio
press "Save the finished video to your Mac" 1; press "30 fps"; press Resolution; shot 5-sizes; ui type 1440; ui key 36; sleep 0.5; shot 5-size-chosen
ui key 36; sleep 1.5; shot 5-export-progress
TRIES=360 check "the film is exported" is 'ls "$SAVES" | grep -c "^Harbor.*mp4"' 1
sleep 1; note "$("$WORK/media" info "$(newest mp4)")"
press "Save the finished video to your Mac" 1; press GIF 0.8; shot 5-export-gif; ui key 36
TRIES=240 check "the GIF is exported" is 'files gif' 2; sleep 0.8; shot 5-gif-exported
note "$("$WORK/media" info "$(newest gif)")"; cp "$(newest gif)" "$OUT/5-harbor.gif"
[ "$BEFORE" = "$(shasum "$HARBOR")" ] && note "the chosen file is untouched"

section "6 the keys of the bar"
pref recordingStartDelaySeconds -int 3
ui key 19 cmd,shift; sleep 1; ui key 36; sleep 1.2; shot 6-return
ui key 36; sleep 0.8; shot 6-countdown; ui key 53; sleep 3.6
check "Escape calls the countdown off" is 'item | grep -c "recording"' 0

ui windows BetterShot > "$OUT/windows.txt"; ui ax tree BetterShot 10 > "$OUT/tree.txt"
alive; note "$WRONG steps went wrong, $((SECONDS - START)) seconds"
