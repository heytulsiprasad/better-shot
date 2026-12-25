#!/bin/bash
# What a person sees of links, files from Finder, Services, text recognition, share options, and the age limit.
. proof/lib.sh

# --- helpers
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }                # seconds, command
# The icon service of GitHub's Intel Macs stops at every icon, and whoever asks for one waits for ever: Finder and the file
# panels too. Without the service everyone gets a plain icon at once (actions/runner-images 14751).
icons() { local agent="gui/$UID/com.apple.iconservices.iconservicesagent"; limit 20 launchctl bootout "$agent"; limit 20 launchctl disable "$agent"; }
hotkey() { pref "bs_hotkey_$1" -data "$(printf '{"keyCode":%d,"modifiers":%d,"enabled":true}' "$2" "$3" | xxd -p | tr -d '\n')"; }
section() { note "--- $1, after $((SECONDS - START)) s"; ui answers BetterShot || alive; }
roll() { film "$1" "$2"; FILMS="${FILMS:-} $1"; }                  # name seconds; the films are converted at the end
link() { note "link: $1"; open "bettershot://$1"; }
# Frame of the first window with at least this size: frame <app> <min w> <min h>
frame() { ui windows "$1" | awk -v w="$2" -v h="$3" '$5 >= w && $6 >= h { print $3, $4, $5, $6; exit }'; }
# Middle of the first visible element with this role and name, inside a frame when one is given: spot <app> <role> <name> [x y w h]
spot() {
  ui ax tree "$1" 60 | grep -E "^ *$2 " | grep -F -- "$3" | sed -E 's/.* (-?[0-9]+),(-?[0-9]+) ([0-9]+)x([0-9]+)$/\1 \2 \3 \4/' |
    awk -v x="${4:-}" -v y="${5:-0}" -v w="${6:-0}" -v h="${7:-0}" '$3 > 0 && $4 > 0 { a = int($1 + $3 / 2); b = int($2 + $4 / 2)
      if (x == "" || (a >= x && a <= x + w && b >= y && b <= y + h)) { print a, b; exit } }'
}
press() {
  local at; at=$(spot "$@")
  [ -n "$at" ] || { note "NOT FOUND: $2 “$3”"; ui ax tree "$1" 60 > "$OUT/missing-$2-${3// /-}.txt"; return 1; }
  ui click $at
}
# A picture of a window with a little of its surroundings: around <name> <min w> <min h> [margin]
around() {
  local x y w h m="${4:-40}"; read -r x y w h < <(frame BetterShot "$2" "$3")
  [ -n "${x:-}" ] || { note "NO WINDOW for $1"; shot "$1"; return; }
  x=$((x - m)); y=$((y - m)); w=$((w + 2 * m)); h=$((h + 2 * m))
  [ $x -lt 0 ] && { w=$((w + x)); x=0; }; [ $y -lt 0 ] && { h=$((h + y)); y=0; }
  shotrect "$1" $x $y $w $h
}
toast() { note "toast after $(ui wait BetterShot 200 50) ms"; sleep 0.6; around "$1" 200 50; }
# Scrolls the page in Settings until the element is well inside the window: reveal <role> <name>
reveal() {
  local x y wx wy ww wh try
  read -r wx wy ww wh < <(frame BetterShot 780 600)
  ui move $((wx + ww - 260)) $((wy + wh / 2))
  for try in 1 2 3 4 5 6 7 8 9 10; do
    read -r x y < <(spot BetterShot "$1" "$2")
    [ -n "${y:-}" ] || { note "NOT FOUND: $2"; return 1; }
    [ "$y" -gt $((wy + 90)) ] && [ "$y" -lt $((wy + wh - 90)) ] && return
    if [ "$y" -gt $((wy + wh - 90)) ]; then ui scroll 0 -60 "" 5; else ui scroll 0 60 "" 3; fi
    sleep 0.4
  done
}
settings() { link settings; ui wait BetterShot 780 600 > /dev/null; sleep 1; press BetterShot AXStaticText General; sleep 0.7; }
close() { ui key 13 cmd; ui gone BetterShot "$1" "$2" 4000 > /dev/null || { note "A WINDOW IS STILL OPEN"; shot "still-open-$SECONDS"; }; }
count() { note "$1: $(ls "$LIBRARY" | grep -c '\.png$') pictures in the library, $(ls "$SAVES" | wc -l | tr -d ' ') saved files, $(ls ~/.Trash 2>/dev/null | wc -l | tr -d ' ') files in the Trash"; }

# --- the storage is invented, and nothing here uploads
icons > "$OUT/icons.txt" 2>&1
defaults write com.apple.dock autohide -bool true; killall Dock
ui wallpaper "$PWD/Resources/Onboarding/coast.png"
FILES="$HOME/Offsite"; mkdir -p "$FILES" "$HOME/Desktop/Trips"
cp proof/files/Guide.png "$FILES/"; cp Resources/Onboarding/screenshot-demo.mp4 "$FILES/Walkthrough.mp4"; echo "This is not a picture." > "$FILES/Broken.png"
fresh
pref ApplePersistenceIgnoreState -bool true; pref NSQuitAlwaysKeepsWindows -bool false   # no window comes back by itself
pref bs_r2_accountID 0123456789abcdef0123456789abcdef; pref bs_r2_bucket captures; pref bs_r2_privateBucket captures-private
pref bs_r2_publicBaseURL https://share.example.com; pref bs_r2_enabled -bool true; pref bs_r2_enabledMigrated -bool true
for key in accessKeyID secretAccessKey; do security add-generic-password -A -U -s com.bettershot.app.r2 -a $key -w EXAMPLE; done
hotkey 17 14 768                                                    # ⌘⇧E Edit Clipboard
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
/System/Library/CoreServices/pbs -update
area="x=200&y=300&width=640&height=400"; note "screen: $(ui size)"; START=$SECONDS
launch

section "1 links"; roll 01-links 36
link "capture/region?$area&action=upload"; toast 01-link-refused
settings; reveal AXCheckBox "Allow other apps"; around 01-permission-off 780 600 10
press BetterShot AXCheckBox "Allow other apps"; sleep 0.7; around 01-permission-on 780 600 10; close 780 600
link "capture/region?$area&action=copy,save"; toast 01-link-saved
note "saved: $(ls "$SAVES")"; sips -g pixelWidth -g pixelHeight "$SAVES"/* | tail -2 | tee -a "$OUT/notes.txt"
link "capture/region?$area&action=upload"; note "question after $(ui wait BetterShot 240 300) ms"; sleep 1; shot 01-upload-question
press BetterShot AXButton Cancel; sleep 1; shot 01-after-cancel
link "capture/region?x=10&y=10&width=-5&height=40"; sleep 0.8; around 01-bad-value 200 50
wait "$FILM_PID"

section "2 Finder and the share options"; roll 02-finder-and-share 36
open "$FILES"; for _ in $(seq 20); do at=$(ui ax center Finder Guide.png) && break; sleep 0.4; done
ui click $at; sleep 0.5; press Finder AXMenuBarItem File; sleep 0.8; ui move $(spot Finder AXMenuItem "Open With"); sleep 2; shot 02-open-with
press Finder AXMenuItem BetterShot || ui key 53
note "editor after $(ui wait BetterShot 700 500 15000) ms"; sleep 2; shot 02-opened-from-finder
press BetterShot AXButton Share $(frame BetterShot 700 500); sleep 1
press BetterShot AXCheckBox "Protect with a password"; sleep 0.8; around 02-share-password 280 250
press BetterShot AXPopUpButton "Link stops working after"; sleep 0.8; shot 02-share-end-date-menu
press BetterShot AXMenuItem "7 days"; sleep 0.8; around 02-share-end-date 280 250
ui key 53; sleep 0.5; close 700 500
wait "$FILM_PID"

section "3 text from a picture, and services"; roll 03-text 26
ui click $(ui ax tree BetterShot 3 | grep AXMenuBarItem | tail -1 | sed -E 's/.* (-?[0-9]+),(-?[0-9]+) ([0-9]+)x([0-9]+)$/\1 \2 \3 \4/' | awk '{ print int($1 + $3 / 2), int($2 + $4 / 2) }')
sleep 1.2; shot 03-menu; press BetterShot AXButton "Recognize Text in Image"; sleep 2; shot 03-panel
ui key 5 cmd,shift; sleep 1.2; ui type "$FILES/Guide.png"; sleep 0.8; ui key 36; sleep 1.2; shot 03-choose; ui key 36
for _ in $(seq 40); do [ -n "$(spot BetterShot AXButton "Open Link")" ] && break; sleep 0.3; done
around 03-text-with-link 200 50 60; pbpaste > "$OUT/recognized.txt"; note "clipboard: $(tr '\n' '|' < "$OUT/recognized.txt")"
note "service: $(ui service "Pin with BetterShot" "$FILES/Guide.png")"; sleep 1.5; shot 03-pinned-by-a-service
wait "$FILM_PID"

section "4 every other link, and a movie from the clipboard"
for one in "capture/previous?action=save" "capture/fullscreen?display=1&delay=1&cursor=true&action=save" "ocr?x=200&y=300&width=640&height=400&linebreaks=false" \
           "ocr?filepath=$FILES/Guide.png" "open?filepath=$FILES/Broken.png" "history" "history" "restore" "desktop-icons/toggle" "desktop-icons/toggle" "erase" "capture/region?x=1"; do
  link "$one"; sleep 1.8; name=${one%%\?*}; shot "04-$(printf %02d $((n = ${n:-0} + 1)))-${name//\//-}"
done
osascript -e "set the clipboard to (POSIX file \"$FILES/Walkthrough.mp4\")"; ui key 14 cmd,shift
note "studio after $(ui wait BetterShot 700 500 15000) ms"; sleep 2.5; shot 04-movie-from-the-clipboard; close 700 500
link "record?$area"; sleep 5; shot 04-recording-by-link; link record/pause; sleep 1; link record/pause; sleep 1; link record/stop; sleep 4; shot 04-recording-stopped
find "$LIBRARY" -name "screen.mov" -exec ls -la {} \; | tee -a "$OUT/notes.txt"
alive; count "after the links"

quit; python3 proof/old.py "$LIBRARY" 40; pref bs_r2_enabled -bool false; launch 4
section "5 sharing is off, and the limit by age"; roll 05-age-limit 28
link "capture/region?$area&action=upload"; toast 05-sharing-is-off
settings; reveal AXPopUpButton "Remove captures older than"; press BetterShot AXPopUpButton "Remove captures older than"; sleep 0.8; shot 05-age-choices
press BetterShot AXMenuItem "1 month"; sleep 2; shot 05-age-question
press BetterShot AXButton "Remove Older Captures"; sleep 3; shot 05-age-limit-on; count "after the age limit"
wait "$FILM_PID"; alive

section "6 what the person with the link and the password sees"
python3 -m http.server 8123 --bind 127.0.0.1 --directory proof/files > /dev/null 2>&1 & server=$!
open -a Safari http://127.0.0.1:8123/capture.html; ui wait Safari 500 400 15000 > /dev/null; sleep 4; shot 06-password-page
ui type abcd-efgh-jkmn-pqrs; ui key 36; sleep 6; shot 06-password-page-open
kill $server; note "all done after $((SECONDS - START)) s"
for FILM in $FILMS; do cut; done
