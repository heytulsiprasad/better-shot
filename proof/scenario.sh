#!/bin/bash
# Objects, pictures, canvas sizes, projects, and the ways out of the image editor, as a person uses them.
. proof/lib.sh
P=/tmp/pictures; rm -rf "$P"; mkdir -p "$P/Out"
swiftc -O proof/pad.swift -o "$WORK/Pad" & PAD=$!
swiftc proof/pictures.swift -o "$WORK/pictures" && "$WORK/pictures" draw "$P" || exit 1
wait $PAD || exit 1
cp "$P/Report.png" "$P/Overview.png"
# macOS knows the file type of a project only from an app that is registered, as every installed app is.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
X=20; Y=40; W=1480; H=940   # the editor window. The pad stands at its right.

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
until_() { local try; for try in $(seq 1 "$1"); do "${@:2}" && return; sleep 0.1; done; return 1; }   # looks, command
editors() { ui windows BetterShot | awk '$5 >= 600 && $6 >= 400' | wc -l; }
more_editors() { [ "$(editors)" -gt "$1" ]; }
arrange() { sleep 0.8; ui place BetterShot $X $Y $W $H > /dev/null; sleep 0.6; }
edit() {  # opens a copied picture with the key for "Edit Clipboard Image"
  local before try; before=$(editors); note "$1: $("$WORK/pictures" copy "$P/$1.png")"
  for try in 1 2 3; do
    ui key 14 cmd,shift; until_ 60 more_editors "$before" && { arrange; return; }
    note "no editor 6 s after key number $try, $(ui front)"
  done
  note "NO EDITOR FOR $1"; alive; return 1
}
large() { ui windows | awk '$5 >= 300 && $6 >= 200' | wc -l; }   # windows of every app, because another process draws the file panels
larger() { [ "$(large)" -gt "$1" ]; }
panel() {  # <large windows before> <picture>: waits for a panel of macOS
  until_ 80 larger "$1" && { sleep 1; shot "$2"; return; }
  note "$2: NO PANEL, $(ui front)"; shot "$2"; sample "$APP_PID" 1 -file "$OUT/$2.txt" > /dev/null 2>&1; return 1
}
go() { ui key 5 cmd,shift; sleep 1; ui type "$1"; sleep 0.6; ui key 36; sleep 1; }   # goes to a path in a file panel
choose() { local at; at=$(ui ax center BetterShot "$1") && ui click $at || { note "NO ENTRY $1"; ui key 53; }; sleep 0.5; }   # in an open menu
more() { ui click $(ui ax center BetterShot More); sleep 0.6; [ -n "$2" ] && shot "$2"; choose "$1"; }
with() { "$WORK/ui" hold "$1" 60000 & HOLD=$!; sleep 0.2; }   # holds a key until `free`
free() { kill $HOLD; wait $HOLD 2> /dev/null; ui hold "$1" 10; }
canvas() {  # <width in pixels>: finds the picture on the screen
  read -r L T WIDE _ <<< "$(ui ax image BetterShot)"; Z=$(awk -v points="$WIDE" -v pixels="$1" 'BEGIN { print points / pixels }')
  note "the picture starts at $L,$T, one pixel is $Z points"
}
at() { awk -v l="$L" -v t="$T" -v z="$Z" -v x="$1" -v y="$2" 'BEGIN { printf "%d %d", l + x * z, t + y * z }'; }  # a pixel of the picture
box() { echo $((1580 + $1 * 110)) 450; }                              # a file of the pad: 0 is Phone.png, 1 is Harbor.png
front() { ui click $((X + 318)) $((Y + H - 95)); sleep 0.4; }         # a drop leaves the other app in front. Beside the picture nothing happens
shows() { ui ax shows BetterShot "$1"; }
hides() { ! shows "$1"; }
settled() { sleep 0.3; until_ 80 hides "Preparing the image" || note "NOT SETTLED"; sleep 0.4; }   # the canvas is made in the background
drop() {  # <hint> <picture> <from> <to> [modifier]: lets the file go when the hint is there and photographed
  local go="$WORK/$2.go" drag
  UNTIL="$go" "$WORK/ui" drag $3 $4 "$5" 15000 & drag=$!
  until_ 100 shows "$1" || note "NO HINT $1"
  shot "$2"; touch "$go"; wait $drag
  until_ 30 hides "$1"; sleep 1
  shows "$1" && note "THE HINT $1 IS STILL THERE, SO IT IS NOT GONE" || note "the hint $1 came, and 1 s after the drop it is gone"
  settled
}
start() { quit; launch 4; }
messages() { log show --last 6m --style compact --predicate 'process == "BetterShot" OR process CONTAINS "PanelService"' | tail -400 > "$OUT/log.txt"; }
section() { note "--- $1, after $((SECONDS - START)) s"; ui answers BetterShot || { alive; mv "$OUT/stuck.txt" "$OUT/stuck-before-${1%% *}.txt"; start; }; }

icons > "$OUT/icons.txt" 2>&1
note "icons after $(limit 10 "$WORK/pictures" icon "$P/Report.png" /System/Applications/TextEdit.app "$OUT/icons.txt" || echo "more than 10000") ms"
fresh
pref ApplePersistenceIgnoreState -bool true; pref NSQuitAlwaysKeepsWindows -bool false   # no window comes back by itself
hotkey 17 14 768; hotkey 13 31 4352                                   # ⌘⇧E Edit Clipboard Image, ⌃⌘O Open Image or Project
pad 1520 40 380 460 "$P/Phone.png" "$P/Harbor.png" "$P/Out"
note "screen $(ui size)"; START=$SECONDS
launch
edit Report || { messages; exit 1; }
ui ax tree BetterShot 8 > "$OUT/tree.txt"

section "1 objects"
canvas 1600; ui ax press BetterShot Arrow; sleep 0.4
ui key 15; ui drag $(at 64 176) $(at 556 414); sleep 0.3
ui key 0; ui drag $(at 330 640) $(at 330 420); sleep 0.3
ui key 4; ui key 0 cmd; sleep 0.3; ui key 2 cmd; sleep 0.5; pic 01-duplicate
ui drag $(at 200 330) $(at 674 314); sleep 0.4
with opt; ui drag $(at 674 314) $(at 1164 314) opt; free opt; sleep 0.4; pic 01-option-drag
with shift; ui drag $(at 1164 314) $(at 1010 200) shift; free shift; sleep 0.4; pic 01-shift-drag
ui key 6 cmd; sleep 0.3

section "2 a picture as an object"
film 02-picture 20
drop "Add as Object" 02-hint "$(box 1)" "$(at 800 500)"
front; ui click $(at 800 500); sleep 0.4
ui drag $(at 1400 900) $(at 800 500); sleep 0.3
ui drag $(at 500 300) $(at 1180 690); sleep 0.3
read -r rx ry <<< "$(at 1480 490)"; ui drag $((rx + 12)) $((ry - 8)) $((rx + 26)) $((ry + 40)); sleep 0.4; pic 02-turned
ui key 11; ui drag $(at 1140 70) $(at 1500 134); sleep 0.3
ui key 4; ui key 11; ui drag $(at 960 600) $(at 1200 800); sleep 0.5; ui key 4; ui click $(at 1560 980); sleep 0.4; pic 02-picture
note "Phone: $("$WORK/pictures" copy "$P/Phone.png")"; ui key 9 cmd; sleep 1; pic 02-pasted; ui key 6 cmd; sleep 0.4

section "3 a project"
PROJECT="$P/Out/Report.bettershotproj"
BEFORE=$(large); ui key 1 cmd,shift
if panel $BEFORE 03-save-panel; then go "$P/Out"; shot 03-save-folder; ui key 36; else ui key 53; fi
until_ 60 test -d "$PROJECT" || note "NO PROJECT, only $(ls "$P/Out" | xargs)"
note "the project holds: $(ls "$PROJECT" | xargs)"
cmp "$P/Report.png" "$PROJECT/original.png" && note "its picture is the untouched one"

section "4 two pictures side by side"
edit Overview; canvas 1600
drop "Place Right" 04-hint "$(box 0)" "$(at 1520 500)"; pic 04-combined
front; ui key 6 cmd; sleep 0.8
with opt; drop "Place Below" 04-hint-own-size "$(box 0)" "$(at 800 940)" opt; free opt; pic 04-own-size
front; ui key 6 cmd; sleep 0.8

section "5 the canvas beyond the picture"
ui key 8; sleep 0.8; canvas 1600
ui drag $(at 1600 1000) $(at 1676 1090); sleep 1; pic 05-beyond
ui click $(ui ax center BetterShot "Automatic Fill"); sleep 0.6; shot 05-fill; choose Transparent; pic 05-transparent
ui key 36; settled; pic 05-expanded

section "6 a new size"
more "Resize Image" 06-menu; pic 06-sheet; ui type 800; sleep 0.4; pic 06-typed; ui key 36; settled; pic 06-resized

section "7 even margins, and objects from one window to the other"
edit Uneven; ui ax center BetterShot "Auto Balance" > /dev/null || ui ax press BetterShot Background; sleep 0.6; pic 07-uneven
canvas 1500; ui ax press BetterShot "Auto Balance"; settled; pic 07-balanced
ui ax press BetterShot "Auto Balance"; settled; pic 07-message
ui key 6 cmd; sleep 0.8; ui key 15; ui drag $(at 596 546) $(at 820 640); sleep 0.3; ui key 4; ui key 8 cmd; sleep 0.3; pic 07-copied
ui place BetterShot 300 560 $W $H > /dev/null; sleep 0.6; ui click $((X + 700)) $((Y + 14)); sleep 0.8   # to the window behind it
ui key 9 cmd; sleep 0.8; shot 07-pasted

pref bs_appAppearance dark; start; section "8 the project, opened again after a new start"
BEFORE=$(large); EDITORS=$(editors); ui key 31 ctrl,cmd
panel $BEFORE 08-open-panel && { go "$PROJECT"; shot 08-open-file; ui key 36; }
if until_ 80 more_editors "$EDITORS"; then arrange; settled; else note "THE PROJECT DID NOT OPEN"; ui key 53; sleep 0.5; edit Report; fi
pic 08-opened
BEFORE=$(large); more "Add Image"
panel $BEFORE 08-add-panel && { go "$P/Phone.png"; ui key 36; sleep 1.5; } || ui key 53
pic 08-added; ui key 6 cmd; sleep 0.4

section "9 out of the editor"
film 09-drag-out 9
ui drag $(ui ax center BetterShot "Drag the finished image out as a file") 1710 220 "" 700
until_ 60 test -f "$P/Out/Report.png" || note "NO FILE AFTER THE DRAG"
sleep 1; shot 09-dragged
note "the dragged file: $(sips -g pixelWidth -g pixelHeight "$P/Out/Report.png" | awk '/pixel/ { print $2 }' | xargs)"; cp "$P/Out/Report.png" "$OUT/09-file.png"
front; ui ax press BetterShot Pin; sleep 1.5; shot 09-pin; front
ui click $(ui ax center BetterShot "Share with Apps"); sleep 2.5; shot 09-share; ui key 53; sleep 0.5
BEFORE=$(large); ui key 35 cmd; panel $BEFORE 09-print

note "all done after $((SECONDS - START)) s, keys still down: $(ui modifiers)"; alive
for name in 02-picture 09-drag-out; do FILM=$name; cut; done
grep -qE "NO |NOT |STUCK|CRASHED" "$OUT/notes.txt" && messages
[ -z "$(grep -E "NO |NOT |STUCK|CRASHED" "$OUT/notes.txt")" ]
