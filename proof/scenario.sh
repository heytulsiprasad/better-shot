#!/bin/bash
# What a person sees of links, files from Finder, Services, text recognition, share options, and the age limit.
. proof/lib.sh
FILES="$HOME/Desktop/Offsite"; mkdir -p "$FILES"; cp proof/files/Guide.png "$FILES/"
read -r width height bar scale < <(ui size); note "screen $width x $height, menu bar $bar, scale $scale"
area="x=200&y=300&width=640&height=400"

# --- helpers
link() { note "link: $1"; open "bettershot://$1"; }
# Frame of the first window with at least this size: frame <app> <min w> <min h>
frame() { ui windows "$1" | awk -v w="$2" -v h="$3" '$5 >= w && $6 >= h { print $3, $4, $5, $6; exit }'; }
# Middle of the first element with this role and name, inside a frame when one is given: spot <app> <role> <name> [x y w h]
spot() {
  ui ax tree "$1" 60 | grep -E "^ *$2 " | grep -F -- "$3" | sed -E 's/.* (-?[0-9]+),(-?[0-9]+) ([0-9]+)x([0-9]+)$/\1 \2 \3 \4/' |
    awk -v x="${4:-}" -v y="${5:-0}" -v w="${6:-0}" -v h="${7:-0}" '{ a = int($1 + $3 / 2); b = int($2 + $4 / 2) }
      x == "" || (a >= x && a <= x + w && b >= y && b <= y + h) { print a, b; exit }'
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
count() { note "$1: $(ls "$LIBRARY" | grep -c '\.png$') pictures in the library, $(ls "$SAVES" | wc -l | tr -d ' ') saved files, $(ls ~/.Trash 2>/dev/null | wc -l | tr -d ' ') files in the Trash"; }

# --- the storage is invented, and nothing here uploads
fresh
pref bs_r2_accountID 0123456789abcdef0123456789abcdef; pref bs_r2_bucket captures; pref bs_r2_privateBucket captures-private
pref bs_r2_publicBaseURL https://share.example.com; pref bs_r2_enabled -bool true; pref bs_r2_enabledMigrated -bool true
for key in accessKeyID secretAccessKey; do security add-generic-password -A -U -s com.bettershot.app.r2 -a $key -w EXAMPLE; done
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
/System/Library/CoreServices/pbs -update
launch
film 00-links-files-and-text 100

# 1. A link from anywhere is refused until the person allows it.
link "capture/region?$area&action=upload"; toast 01-link-refused
settings; reveal AXCheckBox "Allow other apps"; around 02-permission-off 780 600 10
press BetterShot AXCheckBox "Allow other apps"; sleep 0.7; around 03-permission-on 780 600 10
ui key 13 cmd; ui gone BetterShot 780 600 > /dev/null

# 2. Then a link captures without a click, and an upload asks first.
link "capture/region?$area&action=copy,save"; toast 04-link-saved
note "saved: $(ls "$SAVES")"; sips -g pixelWidth -g pixelHeight "$SAVES"/* | tail -2 | tee -a "$OUT/notes.txt"
link "capture/region?$area&action=upload"; note "question after $(ui wait BetterShot 240 300) ms"; sleep 1; shot 05-upload-question
press BetterShot AXButton Cancel; sleep 1; shot 06-after-cancel
link "capture/region?x=10&y=10&width=-5&height=40"; sleep 0.8; around 07-bad-value 200 50

# 3. Finder offers the app for a picture, and the editor has the new share options.
open "$FILES"; ui wait Finder 400 300 > /dev/null; sleep 1.5
ui click $(ui ax center Finder Guide.png); sleep 0.5
press Finder AXMenuBarItem File; sleep 0.8; ui move $(spot Finder AXMenuItem "Open With"); sleep 2; shot 08-open-with; press Finder AXMenuItem BetterShot
note "editor after $(ui wait BetterShot 700 500 15000) ms"; sleep 3; shot 09-opened-from-finder
press BetterShot AXButton Share $(frame BetterShot 700 500); sleep 1
press BetterShot AXCheckBox "Protect with a password"; sleep 0.8; around 10-share-password 280 250
press BetterShot AXPopUpButton "Link stops working after"; sleep 0.8; shot 11-share-end-date-menu
press BetterShot AXMenuItem "7 days"; sleep 0.8; around 12-share-end-date 280 250
ui key 53; sleep 0.5

# 4. Text from a picture file, through the menu bar and through a service.
ui click $(ui ax tree BetterShot 3 | grep AXMenuBarItem | tail -1 | sed -E 's/.* (-?[0-9]+),(-?[0-9]+) ([0-9]+)x([0-9]+)$/\1 \2 \3 \4/' | awk '{ print int($1 + $3 / 2), int($2 + $4 / 2) }')
sleep 1.2; shot 13-menu-bar; press BetterShot AXButton "Recognize Text in Image"; sleep 1.5
ui key 5 cmd,shift; sleep 1; ui type "$FILES/Guide.png"; sleep 0.6; ui key 36; sleep 1.2; shot 14-choose-a-picture; ui key 36
for _ in $(seq 40); do [ -n "$(spot BetterShot AXButton "Open Link")" ] && break; sleep 0.4; done
around 15-text-with-link 200 50 60; pbpaste > "$OUT/recognized.txt"; note "clipboard: $(tr '\n' '|' < "$OUT/recognized.txt")"
note "service: $(ui service "Pin with BetterShot" "$FILES/Guide.png")"; sleep 1.5; shot 16-pinned-by-a-service
cut; alive

# 5. Every other link once.
for one in "capture/previous?action=save" "capture/fullscreen?display=1&delay=1&cursor=true&action=save" "ocr?x=200&y=300&width=640&height=400&linebreaks=false" \
           "ocr?filepath=$FILES/Guide.png" "annotate?filepath=$FILES/Guide.png" "history" "history" "restore" "desktop-icons/toggle" "desktop-icons/toggle" "erase" "capture/region?x=1"; do
  link "$one"; sleep 2; name=${one%%\?*}; shot "20-$((n = ${n:-0} + 1))-${name//\//-}"
done
link "record?$area"; sleep 5; shot 21-recording-by-link; link record/pause; sleep 1; link record/pause; sleep 1; link record/stop; sleep 4; shot 22-recording-stopped
find "$LIBRARY" -name "screen.mov" -exec ls -la {} \; | tee -a "$OUT/notes.txt"
alive; count "after the links"

# 6. The limit by age says what goes, and asks.
quit; python3 proof/old.py "$LIBRARY" 40; launch 4
film 01-age-limit 25
settings; reveal AXPopUpButton "Remove captures older than"; press BetterShot AXPopUpButton "Remove captures older than"; sleep 0.8; shot 30-age-choices
press BetterShot AXMenuItem "1 month"; sleep 2; shot 31-age-question
press BetterShot AXButton "Remove Older Captures"; sleep 3; shot 32-age-limit-on; count "after the age limit"
cut; alive

# 7. What the person with the link and the password sees in Safari.
python3 -m http.server 8123 --bind 127.0.0.1 --directory proof/files > /dev/null 2>&1 & server=$!
open -a Safari http://127.0.0.1:8123/capture.html; ui wait Safari 500 400 15000 > /dev/null; sleep 4; shot 40-password-page
ui type abcd-efgh-jkmn-pqrs; ui key 36; sleep 6; shot 41-password-page-open
kill $server
