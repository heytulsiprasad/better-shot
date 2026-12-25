#!/bin/bash
# Objects, pictures, canvas sizes, projects, and the ways out of the image editor, as a person uses them.
. proof/lib.sh
P=/tmp/pictures; rm -rf "$P"; mkdir -p "$P/Out"
swiftc -O proof/pictures.swift -o "$WORK/pictures" && "$WORK/pictures" "$P" || exit 1
# macOS knows the file type of a project only from an app that is registered, as every installed app is.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
X=20; Y=40; W=1480; H=940   # the editor window. Two Finder windows stand at its right.

pic() { shotrect "$1" $((X - 14)) $((Y - 8)) $((W + 28)) $((H + 26)); }
go() { ui key 5 cmd,shift; sleep 1.2; ui type "$1"; sleep 0.8; ui key 36; sleep 1.2; }   # goes to a path in a panel of macOS
edit() {  # opens a file with the key for "Open Image or Project"
  ui key 31 ctrl,cmd; sleep 2; [ -n "$2" ] && shot "$2"; go "$1"; ui key 36
  ui wait BetterShot 900 600 > /dev/null || note "NO EDITOR FOR $1, $(ui front)"; sleep 1.5; ui place BetterShot $X $Y $W $H > /dev/null; sleep 1
  read -r _ BAR <<< "$(ui ax center BetterShot Crop)"   # the height of the toolbar on the screen
}
more() { ui click $(ui ax center BetterShot More); sleep 0.7; [ -n "$2" ] && shot "$2"; ui key "$1"; sleep 0.3; ui key 36; sleep 1; }   # the key of the first letter
with() { "$WORK/ui" hold "$1" 60000 & HOLD=$!; sleep 0.2; }   # holds a key until `free`
free() { kill $HOLD; wait $HOLD 2> /dev/null; ui hold "$1" 10; }
canvas() {  # <picture width> <height> [margin while cropping]: finds the picture on the screen
  read -r L T Z <<< "$(awk -v w="$1" -v h="$2" -v m="${3:-0}" -v l=$((X + 335)) -v r=$((X + W - 34)) -v t=$((BAR + 53)) -v b=$((Y + H - 81)) '
    BEGIN { z = (r - l - 2 * m) / w; if ((b - t - 2 * m) / h < z) z = (b - t - 2 * m) / h; x = (l + r - w * z) / 2; y = (t + b - h * z) / 2; print x, y, z }')"
}
at() { awk -v l="$L" -v t="$T" -v z="$Z" -v x="$1" -v y="$2" 'BEGIN { printf "%d %d", l + x * z, t + y * z }'; }  # a pixel of the picture
start() { quit; launch 4; }

fresh
pref ApplePersistenceIgnoreState -bool true; pref NSQuitAlwaysKeepsWindows -bool false   # no window comes back by itself
pref bs_hotkey_13 -data "$(printf '{"keyCode":31,"modifiers":4352,"enabled":true}' | xxd -p | tr -d '\n')"   # ⌃⌘O
defaults write com.apple.finder FinderSpawnTab -bool false; defaults write com.apple.finder FXPreferredViewStyle icnv; killall Finder; sleep 2
open "$P/Out"; sleep 2; ui place Finder 1520 520 380 400
open "$P"; sleep 1.5; ui place Finder 1520 40 380 460
note "screen $(ui size)"; START=$SECONDS
launch

# 1. Duplicate and ⌥-drag
edit "$P/Report.png" 00-open-panel; canvas 1600 1000; note "the picture starts at $L,$T, one pixel is $Z points"
ui ax tree BetterShot 14 > "$OUT/tree-editor.txt"; ui ax tree Finder 9 > "$OUT/tree-finder.txt"
ui ax press BetterShot Arrow; sleep 0.7
film 01-objects 17
ui key 15; ui drag $(at 64 176) $(at 556 414); sleep 0.3
ui key 0; ui drag $(at 330 640) $(at 330 420); sleep 0.4
ui key 4; ui key 0 cmd; sleep 0.4; ui key 2 cmd; sleep 0.7; pic 01-duplicate
ui drag $(at 200 330) $(at 674 314); sleep 0.5
with opt; ui drag $(at 674 314) $(at 1164 314) opt; free opt; sleep 0.5; pic 01-option-drag
with shift; ui drag $(at 1164 314) $(at 1010 200) shift; free shift; sleep 0.5; pic 01-shift-drag
ui key 6 cmd; sleep 0.4
cut; note "objects done after $((SECONDS - START)) s"

# 2. A picture as an object, with a blur above it
more 0 02-menu; go "$P/Harbor.png"; ui key 36; sleep 1.5; pic 02-added
film 02-picture 12
ui drag $(at 1400 900) $(at 800 500); sleep 0.4
ui drag $(at 500 300) $(at 1180 690); sleep 0.4
read -r rx ry <<< "$(at 1480 490)"; ui drag $((rx + 12)) $((ry - 8)) $((rx + 26)) $((ry + 40)); sleep 0.4; pic 02-turned
ui key 11; ui drag $(at 1140 70) $(at 1500 134); sleep 0.3
ui key 4; ui key 11; ui drag $(at 960 600) $(at 1200 800); sleep 0.6; ui key 4; ui click $(at 1560 980); sleep 0.4; pic 02-picture
cut; note "picture done after $((SECONDS - START)) s"

# 3. A project, opened again after the app was closed
ui key 1 cmd,shift; sleep 2.5; shot 03-save-panel; go "$P/Out"; ui key 36; sleep 3; pic 03-saved
PROJECT=$(ls -d "$P/Out/"*.bettershotproj); note "the project ${PROJECT##*/}: $(ls "$PROJECT" | xargs)"
cmp "$P/Report.png" "$PROJECT/original.png" && note "it holds the untouched picture"
start; edit "$PROJECT" 03-open-panel; pic 03-opened; ui key 0 cmd; sleep 0.5; pic 03-opened-selected
note "project done after $((SECONDS - START)) s"

# 4. Print, share, pin, and drag out
ui key 35 cmd; sleep 3.5; shot 04-print; ui key 53; sleep 1
ui click $(ui ax center BetterShot "Share with Apps"); sleep 3; shot 04-share; ui key 53; sleep 1
film 04-drag-out 11
ui drag $(ui ax center BetterShot "Drag the finished image out as a file") 1720 830 "" 900; sleep 3; cut; shot 04-dragged
note "in the folder: $(ls "$P/Out" | xargs)"
for file in "$P/Out"/*.png; do cp "$file" "$OUT/04-file.png"; note "the file: $(sips -g pixelWidth -g pixelHeight "$file" | awk '/pixel/ { print $2 }' | xargs)"; done
ui ax press BetterShot Pin; sleep 2.5; shot 04-pin
note "ways out done after $((SECONDS - START)) s"; alive

# 5. Two pictures side by side
start; edit "$P/Report.png"; canvas 1600 1000; read -r fx fy <<< "$(ui ax center Finder Phone.png)"; note "Phone.png is at $fx,$fy"
film 05-combine 17
ui drag $fx $fy $(at 1520 500) "" 2500 & sleep 2.3; shot 05-hint; wait $!; sleep 2; pic 05-combined
ui key 6 cmd; sleep 1
with opt; ui drag $fx $fy $(at 800 940) opt 2000 & DRAG=$!; sleep 2; shot 05-hint-own-size; wait $DRAG; free opt; sleep 2; pic 05-own-size
cut; ui key 6 cmd; sleep 1; note "combine done after $((SECONDS - START)) s"

# 6. The canvas beyond the picture
ui key 8; sleep 0.8; canvas 1600 1000 26
film 06-beyond 13
ui drag $(at 1600 1000) $(at 1676 1090); sleep 1; pic 06-beyond
ui click $(ui ax center BetterShot "Automatic Fill"); sleep 0.8; shot 06-fill; ui key 17; sleep 0.3; ui key 36; sleep 0.8; pic 06-transparent
ui key 36; sleep 1.2; pic 06-expanded
cut; note "canvas done after $((SECONDS - START)) s"

# 7. A new size
more 15; pic 07-sheet; ui type 800; sleep 0.5; pic 07-typed; ui key 36; sleep 1.2; pic 07-resized

# 8. Even margins, and objects from one window to the other
edit "$P/Uneven.png"; ui ax press BetterShot Background; sleep 0.8; pic 08-uneven
ui ax press BetterShot "Auto Balance"; sleep 1.2; pic 08-balanced
ui ax press BetterShot "Auto Balance"; sleep 0.8; pic 08-message
ui key 6 cmd; sleep 0.8; canvas 1500 940; ui key 15; ui drag $(at 596 546) $(at 820 640); sleep 0.4; ui key 8 cmd; sleep 0.4; pic 08-copied
ui key 50 cmd; sleep 1; ui key 9 cmd; sleep 1; pic 08-pasted
note "all done after $((SECONDS - START)) s, keys still down: $(ui modifiers)"; alive
