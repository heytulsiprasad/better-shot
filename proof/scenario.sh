#!/bin/bash
# The drawing tools in the real image editor, with real keys, clicks, and drags on a page that is drawn for this.
. proof/lib.sh
swiftc -O proof/page.swift -o "$WORK/page" || exit 1
defaults write com.apple.dock autohide -bool true; killall Dock     # room for the whole page

# Names are what VoiceOver reads. A menu opens with a click, and typing chooses the entry.
press() { ui ax press BetterShot "$1" || note "could not press: $1"; sleep 0.3; }
choose() {
  local at; at=$(ui ax center BetterShot "$1") || { note "no menu: $1"; return; }
  ui click $at; sleep 0.5; ui type "$2"; sleep 0.2; ui key 36; sleep 0.4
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
write() { tap "$1" "$2"; ui type "$3"; ui key 53; sleep 0.2; }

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

fresh
# 17 is the number of that action, 14 the key E, 768 are ⌘ and ⇧.
pref bs_hotkey_17 -data "$(printf '{"keyCode":14,"modifiers":768,"enabled":true}' | xxd -p | tr -d '\n')"
launch; open_page

ui key 46; sleep 0.5; shot 00-highlighter-options                   # M: from now on the app looks for lines of text
film 01-tools 120

note "arrows"
press Arrow                                                         # the tip that points at this tool goes away with it
draw 760 85 1060 85
press Blue;   draw 760 140 1060 140;   press Curved
press Green;  draw 760 195 1060 195;   press Double
press Red;    draw 760 245 1060 245;   press Tapered
press Purple; draw 1120 90 1400 90;    press Standard; choose "Start of the arrow" "Dot"; choose "End of the arrow" "Diamond"
press Orange; draw 1120 165 1400 165;  choose "Start of the arrow" "Bar"; choose "End of the arrow" "Triangle"; choose "Line style" "Dashed"
press Pink;   draw 1120 235 1400 235;  choose "Line style" "Dotted"; choose "End of the arrow" "Square"
shot 02-arrows; part 02-arrows-part 730 26 710 250

note "text styles"
ui key 17                                                           # T
press Blue
write 760 350 "Plain"
write 760 405 "Outline";     choose "Text style" "Bold"
write 760 465 "Box";         choose "Text style" "Box"
write 760 530 "Rounded box"; choose "Text style" "Rounded"
write 1080 350 "Outlined box"; choose "Text style" "Outlined"
write 1080 420 "Soft shadow"; choose "Text style" "Soft"
write 1080 490 "Typewriter"; choose "Text style" "Typewriter"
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
draw 212 370 530 406; press Secure
shot 05-secure-blur
ui key 35; draw 212 426 530 462                                     # P
draw 212 482 530 518; switch "Random blocks"
press "Black out"; draw 212 538 530 574
shot 06-black-out; part 06-redactions-part 30 306 660 280

note "opacity and shadow"
press "Solid rectangle"; press Yellow; draw 90 640 270 745; switch Shadow
draw 300 640 480 745
at=$(ui ax top BetterShot Opacity) && ui click 120 "${at#* }"; sleep 0.4
shot 07-opacity-and-shadow; part 07-opacity-and-shadow-part 40 610 640 164

note "highlighter"
ui key 46                                                           # M
draw 60 108 330 112
press Green; draw 220 156 420 160
press Pink
ui hold cmd 2500 & sleep 0.2; ui path $(at 45 210 90 196 130 218 180 196 230 216 280 198 330 212) cmd; wait $!
press Blue; ui hold shift 2500 & sleep 0.2; draw 45 268 560 262 shift; wait $!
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
defaults write -g AppleInterfaceStyle Dark
launch; open_page; ui key 46; sleep 0.8; shot 11-next-start
alive
