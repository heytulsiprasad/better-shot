#!/bin/bash
# Objects, pictures, canvas sizes, projects, and the ways out of the image editor, as a person uses them.
. proof/lib.sh
P=/tmp/pictures; rm -rf "$P"; mkdir -p "$P/Out"
swiftc -O proof/pad.swift -o "$WORK/Pad" & PAD=$!
swiftc proof/pictures.swift -o "$WORK/pictures" && "$WORK/pictures" draw "$P" || exit 1
wait $PAD
cp "$P/Report.png" "$P/Overview.png"
# macOS knows the file type of a project only from an app that is registered, as every installed app is.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
X=20; Y=40; W=1480; H=940   # the editor window. The pad and a Finder window stand at its right.

limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }   # seconds, command
# The icon service of GitHub's Intel Macs stops at every icon, because its shaders do not fit the virtual graphics card, and
# whoever asks for an icon waits for ever: the file panels too. Without the service everyone gets a plain icon at once
# (actions/runner-images 14751).
icons() {
  local agent="gui/$UID/com.apple.iconservices.iconservicesagent"
  limit 20 launchctl bootout "$agent"; limit 20 launchctl disable "$agent"; launchctl print "$agent" | head -20
}

pic() { shotrect "$1" $((X - 14)) $((Y - 8)) $((W + 28)) $((H + 26)); }
hotkey() { pref "bs_hotkey_$1" -data "$(printf '{"keyCode":%d,"modifiers":%d,"enabled":true}' "$2" "$3" | xxd -p | tr -d '\n')"; }
appears() { local try; for try in $(seq 1 60); do ui windows "${2:-BetterShot}" | grep -q "| $1" && return; sleep 0.15; done; return 1; }   # title, app
arrange() { sleep 1.2; ui place BetterShot $X $Y $W $H > /dev/null; sleep 0.8; }
editors() { ui windows BetterShot | awk '$5 >= 600 && $6 >= 400' | wc -l; }
AS=                                                                   # empty copies a file, data copies only the picture
edit() {  # opens a copied picture with the key for "Edit Clipboard Image"
  local before try; before=$(editors); note "$1 copied, $("$WORK/pictures" copy "$P/$1.png" $AS)"; ui key 14 cmd,shift
  for try in $(seq 1 30); do
    [ "$(editors)" -gt "$before" ] && { arrange; return; }
    [ "$try" = 6 ] && shot "no-$1$AS"; sleep 0.15
  done
  note "NO EDITOR FOR $1 $AS, $(ui front)"; alive
  [ -z "$AS" ] && { AS=data; edit "$1"; }
}
large() { ui windows | awk '$5 >= 400 && $6 >= 200' | wc -l; }   # windows of every app, because another process draws the file panels
panel() {  # <large windows before> <picture>: waits for a panel of macOS
  local try
  for try in $(seq 1 50); do
    [ "$(large)" -gt "$1" ] && { note "$2: a panel after $try looks"; sleep 1.2; shot "$2"; return; }; sleep 0.2
  done
  note "$2: NO PANEL, $(ui front)"; shot "$2"; sample "$APP_PID" 1 -file "$OUT/$2.txt" > /dev/null 2>&1; return 1
}
go() { ui key 5 cmd,shift; sleep 1.2; ui type "$1"; sleep 0.8; ui key 36; sleep 1.2; }   # goes to a path in a file panel
choose() { local at; at=$(ui ax center BetterShot "$1") && ui click $at || { note "NO ENTRY $1"; ui key 53; }; sleep 0.8; }   # in an open menu
more() { ui click $(ui ax center BetterShot More); sleep 0.8; [ -n "$2" ] && shot "$2"; choose "$1"; }
with() { "$WORK/ui" hold "$1" 60000 & HOLD=$!; sleep 0.2; }   # holds a key until `free`
free() { kill $HOLD; wait $HOLD 2> /dev/null; ui hold "$1" 10; }
canvas() {  # <width in pixels>: finds the picture on the screen
  read -r L T WIDE _ <<< "$(ui ax image BetterShot)"; Z=$(awk -v points="$WIDE" -v pixels="$1" 'BEGIN { print points / pixels }')
  note "the picture starts at $L,$T, one pixel is $Z points"
}
at() { awk -v l="$L" -v t="$T" -v z="$Z" -v x="$1" -v y="$2" 'BEGIN { printf "%d %d", l + x * z, t + y * z }'; }  # a pixel of the picture
box() { echo $((1580 + $1 * 110)) 450; }                              # a file of the pad: 0 is Phone.png, 1 is Harbor.png
front() { ui click $((X + 318)) $((Y + H - 95)); sleep 0.5; }         # a drop leaves the other app in front. Beside the picture nothing happens
start() { quit; launch 4; }
messages() { log show --last 6m --style compact --predicate 'process == "BetterShot" OR process CONTAINS "PanelService"' | tail -400 > "$OUT/log.txt"; }
section() { note "--- $1, after $((SECONDS - START)) s"; ui answers BetterShot || { alive; mv "$OUT/stuck.txt" "$OUT/stuck-before-${1%% *}.txt"; start; }; }

icons > "$OUT/icons.txt" 2>&1
note "icons after $(limit 10 "$WORK/pictures" icon "$P/Report.png" /System/Applications/TextEdit.app "$OUT/icons.txt" || echo "more than 10000") ms"
"$WORK/pictures" late "$WORK" | while read -r line; do note "$line"; done
fresh
pref ApplePersistenceIgnoreState -bool true; pref NSQuitAlwaysKeepsWindows -bool false   # no window comes back by itself
hotkey 17 14 768; hotkey 13 31 4352                                   # ⌘⇧E Edit Clipboard Image, ⌃⌘O Open Image or Project
open "$P/Out"; appears Out Finder; sleep 0.5; note "Finder window: $(ui place Finder 1520 520 380 400)"
pad 1520 40 380 460 "$P/Phone.png" "$P/Harbor.png"
note "screen $(ui size)"; START=$SECONDS
launch
edit Report || { messages; exit 1; }
ui ax tree BetterShot 8 > "$OUT/tree.txt"

section "1 objects"
canvas 1600; ui ax press BetterShot Arrow; sleep 0.7
film 01-objects 17
ui key 15; ui drag $(at 64 176) $(at 556 414); sleep 0.3
ui key 0; ui drag $(at 330 640) $(at 330 420); sleep 0.4
ui key 4; ui key 0 cmd; sleep 0.4; ui key 2 cmd; sleep 0.7; pic 01-duplicate
ui drag $(at 200 330) $(at 674 314); sleep 0.5
with opt; ui drag $(at 674 314) $(at 1164 314) opt; free opt; sleep 0.5; pic 01-option-drag
with shift; ui drag $(at 1164 314) $(at 1010 200) shift; free shift; sleep 0.5; pic 01-shift-drag
ui key 6 cmd; sleep 0.4; cut

section "2 a picture as an object"
film 02-picture 20
ui drag $(box 1) $(at 800 500) "" 2200 & sleep 1.7; shot 02-hint; wait $!; sleep 1
front; ui click $(at 800 500); sleep 0.6
ui drag $(at 1400 900) $(at 800 500); sleep 0.4
ui drag $(at 500 300) $(at 1180 690); sleep 0.4
read -r rx ry <<< "$(at 1480 490)"; ui drag $((rx + 12)) $((ry - 8)) $((rx + 26)) $((ry + 40)); sleep 0.4; pic 02-turned
ui key 11; ui drag $(at 1140 70) $(at 1500 134); sleep 0.3
ui key 4; ui key 11; ui drag $(at 960 600) $(at 1200 800); sleep 0.6; ui key 4; ui click $(at 1560 980); sleep 0.4; pic 02-picture
cut
note "Phone copied, $("$WORK/pictures" copy "$P/Phone.png")"; ui key 9 cmd; sleep 1.2; pic 02-pasted; ui key 6 cmd; sleep 0.6
ui click $(at 1180 690); sleep 0.4; BEFORE=$(large); more "Add Image" 02-menu; panel $BEFORE 02-panel; ui key 53; sleep 0.8

section "3 a project"
BEFORE=$(large); ui key 1 cmd,shift
if panel $BEFORE 03-save-panel; then go "$P/Out"; ui key 36; sleep 3; else ui key 53; fi
PROJECT=$(ls -d "$P/Out/"*.bettershotproj); note "the project ${PROJECT##*/}: $(ls "$PROJECT" | xargs)"
cmp "$P/Report.png" "$PROJECT/original.png" && note "it holds the untouched picture"

section "4 two pictures side by side"
edit Overview; canvas 1600
film 04-combine 18
ui drag $(box 0) $(at 1520 500) "" 2200 & sleep 1.7; shot 04-hint; wait $!; sleep 1.5; pic 04-combined
front; ui key 6 cmd; sleep 1
with opt; ui drag $(box 0) $(at 800 940) opt 2200 & DRAG=$!; sleep 1.7; shot 04-hint-own-size; wait $DRAG; free opt; sleep 1.5; pic 04-own-size
cut; front; ui key 6 cmd; sleep 1

section "5 the canvas beyond the picture"
ui key 8; sleep 1; canvas 1600
film 05-beyond 14
ui drag $(at 1600 1000) $(at 1676 1090); sleep 0.8; pic 05-beyond
ui click $(ui ax center BetterShot "Automatic Fill"); sleep 0.8; shot 05-fill; choose Transparent; pic 05-transparent
ui key 36; sleep 1.5; pic 05-expanded
cut

section "6 a new size"
more "Resize Image" 06-menu; pic 06-sheet; ui type 800; sleep 0.5; pic 06-typed; ui key 36; sleep 1.2; pic 06-resized; ui key 6 cmd; sleep 1

section "7 even margins, and objects from one window to the other"
edit Uneven; ui ax center BetterShot "Auto Balance" > /dev/null || ui ax press BetterShot Background; sleep 0.8; pic 07-uneven
canvas 1500; ui ax press BetterShot "Auto Balance"; sleep 1.2; pic 07-balanced
ui ax press BetterShot "Auto Balance"; sleep 0.8; pic 07-message
ui key 6 cmd; sleep 0.8; ui key 15; ui drag $(at 596 546) $(at 820 640); sleep 0.4; ui key 8 cmd; sleep 0.4; pic 07-copied
ui key 50 cmd; sleep 1; ui key 9 cmd; sleep 1; pic 07-pasted

pref bs_appAppearance dark; start; section "8 the project, opened again after a new start"
BEFORE=$(large); ui key 31 ctrl,cmd
if panel $BEFORE 08-open-panel && [ -n "$PROJECT" ]; then
  EDITORS=$(editors); go "$PROJECT"; ui key 36; sleep 3; [ "$(editors)" -gt "$EDITORS" ] || note "THE PROJECT DID NOT OPEN"; arrange
else ui key 53; sleep 0.5; edit Report; fi
pic 08-opened; ui key 0 cmd; sleep 0.5; pic 08-opened-selected; canvas 1600
with opt; ui drag $(box 0) $(at 1520 500) opt 600; free opt; sleep 1.5; pic 08-dark-own-size; front; ui key 6 cmd; sleep 1

section "9 out of the editor"
film 09-drag-out 11
ui drag $(ui ax center BetterShot "Drag the finished image out as a file") 1800 800 "" 900; sleep 2.5; cut; shot 09-dragged
note "in the folder: $(ls "$P/Out" | xargs)"
for file in "$P/Out"/*.png; do cp "$file" "$OUT/09-file.png"; note "the file: $(sips -g pixelWidth -g pixelHeight "$file" | awk '/pixel/ { print $2 }' | xargs)"; done
front; ui ax press BetterShot Pin; sleep 2; shot 09-pin; front
BEFORE=$(large); ui key 35 cmd; panel $BEFORE 09-print; ui key 53; sleep 1
ui click $(ui ax center BetterShot "Share with Apps"); sleep 3; shot 09-share; ui key 53; sleep 1

note "all done after $((SECONDS - START)) s, keys still down: $(ui modifiers)"; alive
grep -qE "NO |NOT |STUCK|CRASHED" "$OUT/notes.txt" && messages
