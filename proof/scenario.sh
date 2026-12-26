#!/bin/bash
# What a person sees of links, files from Finder, Services, text recognition, share options, and the age limit.
. proof/lib.sh

# --- helpers
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }                # seconds, command
# The icon service of GitHub's Intel Macs stops at every icon, and whoever asks for one waits for ever: Finder and the file
# panels too. Without the service everyone gets a plain icon at once (actions/runner-images 14751).
icons() { local agent="gui/$UID/com.apple.iconservices.iconservicesagent"; limit 20 launchctl bootout "$agent"; limit 20 launchctl disable "$agent"; }
hotkey() { pref "bs_hotkey_$1" -data "$(printf '{"keyCode":%d,"modifiers":%d,"enabled":true}' "$2" "$3" | xxd -p | tr -d '\n')"; }
section() { note "--- $1, after $((SECONDS - START)) s"; unblocked; ui answers BetterShot || alive; }
# A question about the keychain covers everything until somebody answers it, so nothing after it would say anything.
unblocked() { ui windows | grep -q SecurityAgent || return 0; note "macOS ASKS FOR THE KEYCHAIN PASSWORD"; shot keychain-question; exit 1; }
WRONG=0
check() {                                                          # what, then a test that gets some seconds to come true
  local what="$1" try; shift
  for try in $(seq 1 16); do "$@" && { note "ok     $what"; return 0; }; sleep 0.25; done
  WRONG=$((WRONG + 1)); note "WRONG  $what. Windows: $(ui windows BetterShot | tr '\n' ';')"; shot "wrong-$WRONG"; return 1
}
# So many windows of a normal size, and still so many a moment later: a second one comes after the first.
open_windows() { local n="$1"; same() { [ "$(ui windows BetterShot | awk '$2 == 0 && $5 >= 500 && $6 >= 400' | wc -l | tr -d ' ')" = "$n" ]; }; same && { sleep 1; same; }; }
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
  [ -n "$at" ] || { WRONG=$((WRONG + 1)); note "NOT FOUND: $2 “$3”"; ui ax tree "$1" 60 > "$OUT/missing-$2-${3//[^A-Za-z0-9]/-}.txt"; return 1; }
  ui click $at
}
# A picture of a window with a little of its surroundings: around <name> <min w> <min h> [margin]
around() {
  local x y w h m="${4:-40}"; read -r x y w h < <(frame BetterShot "$2" "$3")
  [ -n "${x:-}" ] || { WRONG=$((WRONG + 1)); note "NO WINDOW for $1"; shot "$1"; return; }
  x=$((x - m)); y=$((y - m)); w=$((w + 2 * m)); h=$((h + 2 * m))
  [ $x -lt 0 ] && { w=$((w + x)); x=0; }; [ $y -lt 0 ] && { h=$((h + y)); y=0; }
  shotrect "$1" $x $y $w $h
}
toast() { note "toast after $(ui wait BetterShot 100 40) ms"; sleep 0.6; around "$1" 100 40; }
# Scrolls the page in Settings until the element is well inside the window: reveal <role> <name>
reveal() {
  local x y wx wy ww wh try
  read -r wx wy ww wh < <(frame BetterShot 780 600)
  ui move $((wx + ww - 260)) $((wy + wh / 2))
  for try in 1 2 3 4 5 6 7 8 9 10; do
    read -r x y < <(spot BetterShot "$1" "$2")
    [ -n "${y:-}" ] || { sleep 0.6; continue; }                       # the page is still on its way
    [ "$y" -gt $((wy + 90)) ] && [ "$y" -lt $((wy + wh - 90)) ] && return
    if [ "$y" -gt $((wy + wh - 90)) ]; then ui scroll 0 -60 "" 5; else ui scroll 0 60 "" 3; fi
    sleep 0.4
  done
}
settings() { link settings; ui wait BetterShot 780 600 > /dev/null; sleep 1; press BetterShot AXStaticText '["General"]'; sleep 0.7; }
close() {
  local answer; ui key 13 cmd; ui gone BetterShot "$1" "$2" 2500 > /dev/null && return
  for answer in "Delete and Close" "Discard Changes"; do ui ax press BetterShot "$answer" > /dev/null && break; done   # what was never saved asks
  ui gone BetterShot "$1" "$2" 6000 > /dev/null || { note "A WINDOW IS STILL OPEN"; shot "still-open-$SECONDS"; }
}
count() { note "$1: $(ls "$LIBRARY" | grep -c '\.png$') pictures in the library, $(ls "$SAVES" | wc -l | tr -d ' ') saved files, $(ls ~/.Trash 2>/dev/null | wc -l | tr -d ' ') files in the Trash"; }

# --- the storage is invented, and nothing here uploads
icons > "$OUT/icons.txt" 2>&1
defaults write com.apple.dock autohide -bool true; killall Dock
wallpaper
FILES="$HOME/Offsite"; mkdir -p "$FILES" "$HOME/Desktop/Trips"
cp proof/files/Guide.png "$FILES/"; cp Resources/Onboarding/screenshot-demo.mp4 "$FILES/Walkthrough.mp4"; echo "This is not a picture." > "$FILES/Broken.png"
fresh
pref ApplePersistenceIgnoreState -bool true; pref NSQuitAlwaysKeepsWindows -bool false   # no window comes back by itself
pref bs_r2_accountID 0123456789abcdef0123456789abcdef; pref bs_r2_bucket captures; pref bs_r2_privateBucket captures-private
pref bs_r2_publicBaseURL https://share.example.com; pref bs_r2_enabled -bool true; pref bs_r2_enabledMigrated -bool true
# macOS asks before an app reads a key that another program stored, unless the app is on the list of the item. Only the password of
# the keychain opens that list, so the invented keys are in a keychain of their own.
KEYS="$HOME/Library/Keychains/proof.keychain-db"
security create-keychain -p proof "$KEYS"; security set-keychain-settings "$KEYS"; security unlock-keychain -p proof "$KEYS"
security list-keychains -d user -s "$KEYS" $(security list-keychains -d user | tr -d '"'); security default-keychain -d user -s "$KEYS"
for key in accessKeyID secretAccessKey; do security add-generic-password -A -U -s com.bettershot.app.r2 -a $key -w EXAMPLE "$KEYS"; done
security set-generic-password-partition-list -S "apple-tool:,apple:,cdhash:$(codesign -dvvv "$APP" 2>&1 | sed -n 's/^CDHash=//p')" \
  -s com.bettershot.app.r2 -k proof "$KEYS" > "$OUT/keychain.txt" 2>&1; note "the keychain says $?"
hotkey 17 14 768                                                    # ⌘⇧E Edit Clipboard
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
/System/Library/CoreServices/pbs -update
area="x=200&y=300&width=640&height=400"; note "screen: $(ui size)"; START=$SECONDS
launch
link settings; ui wait BetterShot 780 600 > /dev/null; press BetterShot AXStaticText '["Sharing"]'; sleep 2; unblocked   # this page reads the keys
check "a link for Settings opens Settings and nothing else" open_windows 1; shot 00-settings; close 780 600

section "1 links"
link "capture/region?$area&action=upload"; toast 01-link-refused
settings; reveal AXCheckBox "Allow other apps"; around 01-permission-off 780 600 10
press BetterShot AXCheckBox "Allow other apps"; sleep 0.7; around 01-permission-on 780 600 10; close 780 600
roll 01-links 24                                                   # from here on links work
link "capture/region?$area&action=copy,save"; toast 01-link-saved
note "saved: $(ls "$SAVES")"; sips -g pixelWidth -g pixelHeight "$SAVES"/* | tail -2 | tee -a "$OUT/notes.txt"
check "a link for a capture opens no window" open_windows 0
link "capture/region?$area&action=upload"; note "question after $(ui wait BetterShot 240 300) ms"; sleep 1; shot 01-upload-question
press BetterShot AXButton Cancel; sleep 1; shot 01-after-cancel
link "capture/region?x=10&y=10&width=-5&height=40"; sleep 0.8; around 01-bad-value 200 50
wait "$FILM_PID"

section "2 Finder and the share options"
open "$FILES"; for _ in 1 2 3 4 5; do at=$(limit 8 "$WORK/ui" ax center Finder Guide.png) && break; at=""; sleep 0.5; done
roll 02-finder-and-share 36
if [ -n "$at" ]; then
  # Finder answers slowly on these machines, so the keyboard chooses the app in the menu.
  ui click $at; sleep 0.5; press Finder AXMenuBarItem File; sleep 0.8; ui move $(spot Finder AXMenuItem "Open With"); sleep 2; shot 02-open-with
  ui key 124; sleep 0.8; ui key 125; sleep 0.8; shot 02-open-with-bettershot; ui key 36   # below the default app
  limit 10 "$WORK/ui" wait BetterShot 700 500 9000 > /dev/null || { ui key 53; ui key 53; at=""; }
fi
[ -n "$at" ] || { note "Finder does not answer, so macOS opens the file with BetterShot"; open -a "$APP" "$FILES/Guide.png"; }
note "editor after $(ui wait BetterShot 700 500 15000) ms"; check "Open With opens one editor and nothing else" open_windows 1; shot 02-opened-from-finder
press BetterShot AXButton '["Share",' $(frame BetterShot 700 500); sleep 1                # not “Share with Apps”
press BetterShot AXCheckBox "Protect with a password"; sleep 0.8; around 02-share-password 280 250
press BetterShot AXPopUpButton "Link stops working after"; sleep 0.8; shot 02-share-end-date-menu
press BetterShot AXMenuItem "7 days"; sleep 2; around 02-share-end-date 280 250
ui key 53; sleep 0.5; close 700 500
wait "$FILM_PID"

section "3 text from a picture, and services"; roll 03-text 26
ui click $(ui ax tree BetterShot 3 | grep AXMenuBarItem | tail -1 | sed -E 's/.* (-?[0-9]+),(-?[0-9]+) ([0-9]+)x([0-9]+)$/\1 \2 \3 \4/' | awk '{ print int($1 + $3 / 2), int($2 + $4 / 2) }')
sleep 1.2; shot 03-menu; press BetterShot AXButton "Recognize Text in Image"; sleep 2; shot 03-panel
# Pasted, because the panel can lose a typed letter while it opens the field.
printf %s "$FILES/Guide.png" | pbcopy; ui key 5 cmd,shift; sleep 2; ui key 9 cmd; sleep 1; ui key 36; sleep 1.2; shot 03-choose; ui key 36
for _ in $(seq 40); do [ -n "$(spot BetterShot AXButton "Open Link")" ] && break; sleep 0.3; done
around 03-text-with-link 200 50 60; pbpaste > "$OUT/recognized.txt"; note "clipboard: $(tr '\n' '|' < "$OUT/recognized.txt")"
check "the text of a chosen picture is on the clipboard" grep -q "Bring warm clothes and a good book" "$OUT/recognized.txt"
note "service: $(ui service "Pin with BetterShot" "$FILES/Guide.png")"; sleep 1.5; shot 03-pinned-by-a-service
wait "$FILM_PID"

section "4 every other link, and a movie from the clipboard"
typed() { [ "$(cat "$WORK/pad.txt")" = "$1" ]; }
pad 1180 600 520 300
for one in "capture/previous?action=save" "capture/fullscreen?display=1&delay=1&cursor=true&action=save" "ocr?x=200&y=300&width=640&height=400&linebreaks=false" \
           "ocr?filepath=$FILES/Guide.png" "open?filepath=$FILES/Broken.png" "history" "history" "restore" "desktop-icons/hide" "desktop-icons/show" "erase" "capture/region?x=1"; do
  link "$one"; sleep 1.8; name=${one%%\?*}; n=$((${n:-0} + 1)); shot "04-$(printf %02d $n)-${name//\//-}"
done
osascript -e "set the clipboard to (POSIX file \"$FILES/Walkthrough.mp4\")"; ui key 14 cmd,shift
note "studio after $(ui wait BetterShot 700 500 15000) ms"; sleep 2.5; shot 04-movie-from-the-clipboard; close 700 500
ui click 1300 660; link "record?$area"; sleep 5; ui type "Hi"; check "during a recording by link, letters go to the app that was in front" typed Hi; shot 04-recording-by-link; link record/pause; sleep 1; link record/pause; sleep 1; link record/stop; sleep 4; shot 04-recording-stopped
# Escape, and the link that stops a recording, call off a recording by link that still counts down.
pref recordingStartDelaySeconds -int 9; made() { ls "$LIBRARY/Recordings" | wc -l; }; had=$(made)
idle() { ! ui item BetterShot | grep -q recording && [ "$(made)" = "$had" ]; }
for way in Escape record/stop; do
  ui click 1300 660; link "record?$area"; sleep 1.5; shot "04-countdown-${way##*/}"; if [ "$way" = Escape ]; then ui key 53; else link "$way"; fi
  sleep 10; check "$way calls off a recording by link that counts down" idle; shot "04-countdown-after-${way##*/}"
done
pref recordingStartDelaySeconds -int 0
# Two more ways in which a link could keep the front: an editor that is open behind the other app, and an icon in the Dock.
behind() {                                                         # what
  local had; ui click 1640 860; sleep 0.6; note "$1: before the link $(ui front)"; had=$(cat "$WORK/pad.txt")   # right of the editor
  link "capture/fullscreen?action=save"; sleep 2.5; ui type "x"; check "$1: after a link, letters go to the app that was in front" typed "${had}x"; note "$(ui front)"
}
open -a "$APP" "$FILES/Guide.png"; ui wait BetterShot 700 500 15000 > /dev/null; sleep 1; behind "with an editor open"; shot 04-link-with-an-editor-open; ui click 1200 205; sleep 0.5; close 700 500
quit; pref bs_showInDock -bool true; launch 4; behind "with an icon in the Dock"; shot 04-link-with-a-dock-icon
quit; defaults delete com.bettershot.app bs_showInDock; launch 4
link "settings?tab=sharing"; ui wait BetterShot 780 600 > /dev/null; sleep 1; shot 04-settings-page-by-link; close 780 600
link annotate/clipboard; ui wait BetterShot 700 500 15000 > /dev/null; sleep 1; shot 04-clipboard-by-link; close 700 500
link open; ui wait BetterShot 500 300 > /dev/null; sleep 1.5; shot 04-which-file; ui key 53; sleep 0.5
find "$LIBRARY" -name "screen.mov" -exec ls -la {} \; | tee -a "$OUT/notes.txt"
alive; count "after the links"

quit; python3 proof/old.py "$LIBRARY" 40; pref bs_r2_enabled -bool false; launch 4
section "5 sharing is off, and the limit by age"; roll 05-age-limit 28
link "capture/region?$area&action=upload"; toast 05-sharing-is-off
settings; reveal AXPopUpButton "Remove captures older than"; press BetterShot AXPopUpButton "Remove captures older than"; sleep 0.8; shot 05-age-choices
press BetterShot AXMenuItem "1 month"; for try in $(seq 1 40); do [ -n "$(spot BetterShot AXButton "Remove Older Captures")" ] && break; sleep 0.3; done; sleep 1; shot 05-age-question
press BetterShot AXButton "Remove Older Captures"; sleep 3; shot 05-age-limit-on; count "after the age limit"; close 780 600
wait "$FILM_PID"; alive

section "6 what the person with the link and the password sees"
# By itself this server asks the network for its own name, and macOS then wants a permission from a person.
python3 - > /dev/null 2>&1 <<'PY' & server=$!
import functools, http.server, socketserver
class Server(http.server.ThreadingHTTPServer):
    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "localhost", 8123
Server(("127.0.0.1", 8123), functools.partial(http.server.SimpleHTTPRequestHandler, directory="proof/files")).serve_forever()
PY
open -a Safari http://127.0.0.1:8123/capture.html; ui wait Safari 500 400 15000 > /dev/null
for _ in $(seq 30); do ui ax center Safari "This capture has a password" > /dev/null && break; sleep 1; done; sleep 1; shot 06-password-page
ui type abcd-efgh-jkmn-pqrs; ui key 36; for _ in $(seq 20); do ui ax center Safari "This capture has a password" > /dev/null || break; sleep 1; done; sleep 2; shot 06-password-page-open
kill $server; ui key 13 cmd

section "7 links and files that start the app"
cold() {                                                           # what, how many windows, then what is opened
  quit; open --env DYLD_INSERT_LIBRARIES="$WORK/icon.dylib" -a "$APP" "$3"
  ui wait BetterShot 700 500 15000 > /dev/null; APP_PID=$(pgrep -x BetterShot | head -1); check "$1" open_windows "$2"; shot "07-${1// /-}"
}
cold "a link starts the app with Settings alone" 1 bettershot://settings
cold "a picture starts the app with one editor" 1 "$FILES/Guide.png"
alive; note "$WRONG steps went wrong"; note "all done after $((SECONDS - START)) s"
for FILM in $FILMS; do cut; done
[ "$WRONG" = 0 ]
