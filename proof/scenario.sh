#!/bin/bash
# The drawing tools in the real image editor, with real keys, clicks, and drags on a page that is drawn for this.
. proof/lib.sh
swiftc -O proof/page.swift -o "$WORK/page" || exit 1
defaults write com.apple.dock autohide -bool true; killall Dock     # room for the whole page

# Names are what VoiceOver reads. A slow Mac needs time to draw them.
seek() { local try at; for try in 1 2 3 4 5 6 7 8; do at=$(ui ax "${2:-center}" BetterShot "$1") && { echo "$at"; return; }; sleep 0.5; done; return 1; }
press() { ui ax press BetterShot "$1" || note "could not press: $1"; sleep 0.3; }
choose() {
  local at try line
  for try in 1 2 3 4; do                                            # a slow Mac loses a click now and then
    at=$(seek "$1") || continue
    ui click $at; sleep 0.5
    # "top" takes whole names only: while the menu is not open yet, "Dashed" is also a part of the name of an icon.
    at=$(seek "$2" top) && { ui click $at; sleep 0.4; line=$(ui ax tree BetterShot 26 | grep -F "\"$1\"" | head -1)
      case "$line" in *"\"$2\""*) return ;; esac; note "chosen again: $1, $2, it has ${line##*\[}"; }
    [ -z "$(ui windows BetterShot | awk '$2 >= 100')" ] || { ui key 53; sleep 0.5; }
  done
  note "WRONG  no menu or no entry: $1, $2"
}
# The switch at the right end of a row. The background has a shadow too, further down.
switch() {
  local at; at=$(ui ax top BetterShot "$1") || { note "no switch: $1"; return; }
  ui click $at; sleep 0.3
}
# Points on the page instead of points on the screen.
at() { awk -v p="$*" -v ox="$OX" -v oy="$OY" -v s="$SCALE" 'BEGIN { n = split(p, v, " "); for (i = 1; i < n; i += 2) printf "%d %d ", ox + v[i] * s, oy + v[i + 1] * s }'; }
draw() { ui drag $(at "$1" "$2" "$3" "$4") "${5:-}" 60; sleep 0.2; }
tap() { ui click $(at "$1" "$2"); sleep 0.25; }
part() { read -r px py <<< "$(at "$2" "$3")"; shotrect "$1" "$px" "$py" $(awk -v w="$4" -v h="$5" -v s="$SCALE" 'BEGIN { printf "%d %d", w * s, h * s }'); }
# On a slow Mac the letters come before the field, and then they are the keys of tools.
write() {
  local try
  for try in $(seq 1 40); do
    [ $((try % 13)) = 1 ] && tap "$1" "$2"
    case "$(ui ax focus BetterShot)" in AXText*) break ;; esac; sleep 0.25
  done
  [ "$try" -lt 40 ] || note "WRONG  no field for: $3"
  for try in 1 2 3 4; do
    ui type "$3"; ui ax focus BetterShot | grep -qF "\"$3\"" && break
    note "$([ $try = 4 ] && echo WRONG) typed again: $3, the field has $(ui ax focus BetterShot)"; ui key 0 cmd
  done; ui key 53; sleep 0.2
}
keyboard() { note "the keyboard belongs to: $(ui ax focus BetterShot)"; }

open_page() {
  "$WORK/page" make "$WORK/page.png"
  ui key 14 cmd,shift                                               # ⌘⇧E: Edit Clipboard Image
  note "editor after $(ui wait BetterShot 900 600) ms"; sleep 2
  ui ax press BetterShot "Zoom"; sleep 1.5                          # the Window menu's Zoom
  screencapture -x "$WORK/screen.png"
  read -r OX OY SCALE <<< "$("$WORK/page" find "$WORK/screen.png")"
  note "page at $OX $OY, scale $SCALE"
  [ -n "$SCALE" ] || { shot no-page; exit 1; }
}

# Gives an action a key: number of the action, key code, modifiers.
shortcut() { pref "bs_hotkey_$1" -data "$(printf '{"keyCode":%d,"modifiers":%d,"enabled":true}' "$2" "$3" | xxd -p | tr -d '\n')"; }

fresh
shortcut 17 14 768                                                  # Edit Clipboard Image: ⌘⇧E
shortcut 133 27 0                                                   # Decrease Tool Size: -
launch; open_page
keyboard

ui key 46; sleep 0.5; shot 00-highlighter-options                   # M: from now on the app looks for lines of text
film 01-tools 120

note "arrows"
press Arrow                                                         # the tip that points at this tool goes away with it
draw 760 80 1060 80                                                 # a style applies to the arrow that was drawn last
press Blue;   draw 760 165 1060 165;   press Curved
press Green;  draw 760 200 1060 200;   press Standard; press Double
press Red;    draw 760 245 1060 245;   press Tapered
press Purple; draw 1120 90 1400 90;    press Standard; choose "Start of the arrow" "Dot"; choose "End of the arrow" "Diamond"
press Orange; draw 1120 165 1400 165;  choose "Start of the arrow" "Bar"; choose "End of the arrow" "Triangle"; choose "Line style" "Dashed"
press Pink;   draw 1120 235 1400 235;  choose "Line style" "Dotted"; choose "End of the arrow" "Square"
shot 02-arrows; part 02-arrows-part 730 26 710 250

note "text styles"
ui key 17                                                           # T
press Blue; for _ in 1 2 3 4 5 6; do ui key 27; done                # 48 becomes 36
write 760 330 "Plain"
write 760 395 "Bold outline"; choose "Text style" "Bold Outline"
write 760 460 "Box";          choose "Text style" "Box"
write 760 530 "Rounded box";  choose "Text style" "Rounded Box"
write 1100 330 "Outlined box"; choose "Text style" "Outlined Box"
write 1100 415 "Soft shadow"; choose "Text style" "Soft Shadow"
write 1100 495 "Typewriter";  choose "Text style" "Typewriter"
shot 03-text; part 03-text-part 730 292 710 300

note "counters"
ui key 18                                                           # 1
press Red
tap 780 700; tap 850 700
tap 920 700; press Outline; tap 990 700
tap 1060 690; press Pointer; tap 1130 735
ui key 4; tap 700 780                                               # the select tool and an empty place: nothing is selected
ui key 18; press "A  B  C"; press Filled; press Green
tap 1210 700; tap 1280 700; tap 1350 700
shot 04-counters; part 04-counters-part 730 610 710 164

note "redactions"
ui key 11; draw 212 314 530 350                                     # B
draw 212 370 530 406; press Scrambled
shot 05-secure-blur
ui key 35; draw 212 426 530 462                                     # P
draw 212 482 530 518; switch "Random blocks"
press "Black out"; draw 212 538 530 574
shot 06-black-out; part 06-redactions-part 30 306 660 280

note "opacity and shadow"
press "Solid rectangle"; press Yellow
draw 75 640 245 745
draw 275 640 445 745; switch Shadow
draw 475 640 645 745; switch Shadow
at=$(ui ax top BetterShot Opacity) && ui click 120 "${at#* }"; sleep 0.4
keyboard
shot 07-opacity-and-shadow; part 07-opacity-and-shadow-part 40 610 640 164

note "highlighter"
ui key 46                                                           # M
draw 60 108 330 112
keyboard                                                            # a stroke takes it from the slider
press Green; draw 220 156 420 160
press Pink
ui hold cmd 2500 & sleep 0.2; ui path $(at 45 210 90 196 130 218 180 196 230 216 280 198 330 212) cmd; wait $!
press Blue; ui hold shift 2500 & sleep 0.2; draw 45 252 560 246 shift; wait $!
shot 08-highlighter; part 08-highlighter-part 20 20 690 280

note "saved colors"
press "Save the current color"; press Orange; press "Save the current color"
press Yellow; press "Save the current color"; sleep 0.3
shot 09-saved-colors
cut

ui key 1 cmd; sleep 3                                               # ⌘S
note "saved: $(ls "$SAVES")"
cp "$SAVES"/*.png "$OUT/10-saved-file.png" 2>/dev/null || note "NO SAVED FILE"
ui ax tree BetterShot 14 > "$OUT/tree.txt"
alive; quit

note "after a new start, in the dark appearance"
pref bs_appAppearance dark
launch; open_page                                                   # the highlighter and its color are remembered
draw 60 108 330 112; shot 11-next-start
keyboard

note "without the side panel, its options are in the toolbar"
press "Toggle image inspector"; ui key 0; draw 760 80 1060 80; sleep 0.4; shot 12-no-panel
press "Tool Options"; sleep 0.8; press Green; shot 12-tool-options; ui key 53; sleep 0.4; press "Toggle image inspector"
alive
[ -z "$(grep -E "WRONG|NO |NOT |STUCK|CRASHED" "$OUT/notes.txt")" ]
