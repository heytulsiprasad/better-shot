#!/bin/bash
# What a person does with preview cards and pins, in the real app: the table in Settings, the details on hover, the card keys
# while TextEdit is in front, Quick Look, Trash, swipes, the right-click menu, a pin with its opacity, lock, and way back, and
# what comes after a recording.
source proof/lib.sh
read -r W H _ <<< "$(ui size)"; note "screen: $(ui size)"
WRONG=0
photo() { screencapture -x -C "$OUT/$1.png"; }                                # the whole screen, with the pointer
part() { screencapture -x -C -R "$2,$3,$4,$5" "$OUT/$1.png"; }                # name x y width height
corner() { part "$1" $((W - 440)) $((H - 440)) 440 440; }                     # where the cards are
check() {                                                                     # what, then a test
  local what="$1"; shift
  if "$@"; then note "ok     $what"; else WRONG=$((WRONG + 1)); note "WRONG  $what ($*)"; photo "wrong-$WRONG"; fi
}
hotkey() { pref "bs_hotkey_$1" -data "$(printf '{"keyCode":%d,"modifiers":%d,"enabled":true}' "$2" "$3" | xxd -p | tr -d '\n')"; }

deck() { ui windows BetterShot | grep '| Capture overlay' | head -1; }
place() { deck | awk -v n="${1:-1}" '{ print $3 + $5 - 110, $4 + $6 - 85 - (n - 1) * 140 }'; }   # the middle of the n-th newest card
cards() { deck | awk '{ n = $6 < 300 ? 1 : int(($6 - 200) / 140 + 1.5) } END { print n + 0 }'; }
capture() { local before; before=$(files); ui key 20 cmd,shift; for try in $(seq 1 30); do [ "$(files)" -gt "$before" ] && break; sleep 0.15; done; sleep 0.6; }
files() { ls "$SAVES" | wc -l | tr -d ' '; }
newest() { ls -t "$SAVES"/* | head -1; }
size() { sips -g pixelWidth -g pixelHeight "$1" | awk '/pixel/ { print $2 }' | xargs; }
window() { ui windows "$1" | awk '$2 == 0 && $5 > 300 && $6 > 150 { print $3, $4, $5, $6; exit }'; }
pin() { ui windows BetterShot | grep -v 'Capture overlay\|sharing status' | awk '$2 == 3 && $5 >= 80 && $6 >= 60 { print $3, $4, $5, $6; exit }'; }
text() { ui ax tree TextEdit 8 | grep AXTextArea; }
# Card keys wait until the pointer moved, and it must not end where it began.
nudge() { local x y; read -r x y <<< "$(place "${1:-1}")"; ui move $((x + 14)) $((y + 8)); ui move $((x + RANDOM % 15 - 7)) $((y + RANDOM % 11 - 5)); sleep 0.3; }
menu() { ui right $(place 1); sleep 0.7; }

# --- Settings
settings() {
  local x y w h at
  ui key 1 ctrl,opt; note "Settings after $(ui wait BetterShot 600 400) ms"; sleep 0.8
  read -r x y w h <<< "$(ui windows BetterShot | awk '$5 >= 600 && $6 >= 400 { print $3, $4, $5, $6; exit }')"
  for page in "General|After Capture|settings-after-capture" "Overlay|Close the Card After|settings-cards"; do
    IFS='|' read -r tab group name <<< "$page"
    ui click $(ui ax center BetterShot "$tab"); sleep 0.6; ui move $((x + w * 2 / 3)) $((y + h * 2 / 3))
    for try in $(seq 1 14); do
      at=$(ui ax center BetterShot "$group" | awk '{ print $2 }'); [ "${at:-0}" -lt $((y + 130)) ] && break
      ui scroll 0 -45 "" 3; sleep 0.12
    done
    sleep 0.4; part "$name" "$x" "$y" "$w" "$h"
  done
  ui key 13 cmd; sleep 0.4; [ -z "$(window BetterShot)" ] || ui ax press BetterShot "_XCUI:CloseWindow"
}

# --- Cards
keys() {
  local x y
  capture; capture; check "two captures make two cards" [ "$(cards)" = 2 ]
  ui move $(place 1); sleep 0.8; corner hover-details
  film keys 13
  nudge 2; ui key 8 cmd; sleep 0.8
  check "⌘C copies the older card under the pointer, and it closes" [ "$(ui clip) $(cards)" = "image 1" ]
  nudge 1; ui type "Typed with the pointer on a card. "; ui key 0 cmd; ui key 8 cmd; sleep 0.4
  check "typing, ⌘A, and ⌘C stay with TextEdit" [ "$(ui clip | grep -c 'Typed with the pointer') $(cards)" = "1 1" ]
  ui key 124; nudge 1; ui key 13 cmd; sleep 0.8
  check "⌘W closes the card" [ "$(cards)" = 0 ]
  check "TextEdit keeps its window and stays in front" [ -n "$(window TextEdit)" -a "$(ui front)" = "front=TextEdit keys=TextEdit" ]
  cut
}

option_and_trash() {
  local before
  capture; ui move $(place 1); sleep 0.5; ui click $(ui ax center BetterShot "Copy") opt; sleep 0.6
  check "⌥ and Copy keep the card" [ "$(ui clip) $(cards)" = "image 1" ]
  nudge; ui key 49; sleep 1.2; photo quick-look; before=$(ui windows BetterShot | wc -l); ui key 49; sleep 0.6
  check "Space opens Quick Look and closes it" [ "$(ui windows BetterShot | wc -l)" -lt "$before" ]
  before=$(files); nudge; ui key 51 cmd; sleep 1.2; photo trash-question; ui key 53; sleep 0.6
  check "Escape keeps the capture" [ "$(files) $(cards)" = "$before 1" ]
  nudge; ui key 51 cmd; sleep 1; ui ax press BetterShot "Move to Trash"; sleep 1
  check "⌘⌫ moves the capture to the Trash" [ "$(files) $(cards)" = "$((before - 1)) 0" ]
}

swipes() {
  capture; capture; film swipes 11
  ui move $(place 2); sleep 0.3; ui swipe 52 0 12 1100 & sleep 0.75; corner swipe-follows; wait $!; sleep 0.5
  check "a short swipe springs back" [ "$(cards)" = 2 ]
  ui swipe 130 0 12; sleep 0.8; check "a swipe to the edge closes that card alone" [ "$(cards)" = 1 ]
  ui move $(place 1); ui swipe 0 90 12; sleep 0.8; check "a swipe down hides the deck" [ -z "$(deck)" ]
  tray; photo tray-show-deck; ui ax press BetterShot "Show Capture Deck"; sleep 0.8
  check "Show Capture Deck brings it back" [ "$(cards)" = 1 ]
  cut
}

tray() { ui click $(ui ax tree BetterShot 4 | grep 'AXMenuBarItem.*"BetterShot"' | tail -1 | sed 's/.*\] //; s/[,x]/ /g' | awk '{ print int($1 + $3 / 2), int($2 + $4 / 2) }'); sleep 0.8; }

menus() {
  local before
  ui move $(place 1); sleep 0.8; menu; photo card-menu; ui type op; ui key 124; sleep 0.8; photo card-menu-open-with; ui key 53; ui key 53; sleep 0.4
  before=$(size "$(newest)"); menu; ui type ro; ui key 124; sleep 0.6; photo card-menu-rotate; ui key 36; sleep 1.5
  note "the saved file was $before, and after Rotate Left it is $(size "$(newest)")"; corner card-turned
  check "Rotate Left turns the saved file" [ "$(size "$(newest)")" = "$(echo "$before" | awk '{ print $2, $1 }')" ]
  menu; ui type pr; ui key 36; sleep 2.5; photo print; ui key 53; sleep 0.8
  menu; ui type sha; ui key 36; sleep 1.5; photo share; ui key 53; sleep 0.6
  check "the card is still there after Print and Share" [ "$(cards)" = 1 ]
}

# --- Pins
pins() {
  local x y w h x2 y2 cx=$((W / 2)) fx fy fw fh
  capture; film pin 34
  nudge; ui key 35 cmd; sleep 0.9; read -r x y w h <<< "$(pin)"; note "pin: $x $y $w $h"
  check "⌘P pins the capture and closes its card" [ -n "$x" ]
  local cy=$((y + h / 2)); ui move $cx $cy; sleep 0.6; part pin-hover $((x - 40)) $((y - 40)) $((w + 80)) $((h + 80))
  ui scroll 0 15 "" 6; sleep 0.3; read -r x y w h <<< "$(pin)"; note "after scrolling: $x $y $w $h"
  ui scroll 0 -25 opt 10; sleep 0.4; part pin-opacity $((x - 40)) $((y - 40)) $((w + 80)) $((h + 80))
  ui right $cx $cy; sleep 0.8; photo pin-menu; ui type lo; ui key 36; sleep 0.8; photo pin-locked
  ui click $((FX + FW / 2)) $((FY + FH - 40)); sleep 0.5; note "after a click on the Finder window: $(ui front)"
  ui click $cx $cy; sleep 0.5; check "a click goes through the locked pin to TextEdit" [ "$(ui front)" = "front=TextEdit keys=TextEdit" ]
  tray; photo tray-unlock-pins; ui key 53; sleep 0.5
  ui key 32 ctrl,opt; sleep 0.6; ui move $cx $((cy + 4)); sleep 0.5; part pin-unlocked $((x - 40)) $((y - 40)) $((w + 80)) $((h + 80))
  ui click $cx $((cy + 20)); sleep 0.6; ui key 124; ui key 125 shift; sleep 0.3; read -r x2 y2 _ <<< "$(pin)"
  check "arrow keys move the pin by 1 point, and by 10 with ⇧" [ "$x2 $y2" = "$((x + 1)) $((y + 10))" ]
  part pin-with-keyboard $((x - 40)) $((y - 40)) $((w + 80)) $((h + 80))
  ui key 53; sleep 0.3; check "Escape gives the keyboard back to TextEdit" [ "$(ui front)" = "front=TextEdit keys=TextEdit" ]
  ui key 4 ctrl,opt; sleep 0.4; check "the shortcut hides the pin" [ -z "$(pin)" ]; ui key 4 ctrl,opt; sleep 0.5; check "and shows it" [ -n "$(pin)" ]
  ui move $cx $cy; sleep 0.4; ui drag $((x2 + 13)) $((y2 + 13)) $((FX + FW / 2)) $((FY + FH / 2)) "" 700; sleep 1.2
  note "dropped in the Finder: $(ls "$HOME/Dropped")"; check "the handle drags the pin out as a file" [ "$(ls "$HOME/Dropped" | wc -l | tr -d ' ')" = 1 ]
  photo pin-dropped; ui middle $cx $cy; sleep 0.5; check "a middle click closes the pin" [ -z "$(pin)" ]
  cut
}

# --- A recording, with Save and Copy on in its column of the table
recording() {
  local before cards; before=$(files); cards=$(cards)
  ui key 23 cmd,shift; sleep 1.2; ui ax press BetterShot "Display - record the whole screen"; sleep 4; ui key 15 ctrl,opt
  for try in $(seq 1 80); do [ "$(files)" -gt "$before" ] && break; sleep 0.25; done; sleep 0.8
  check "a recording is saved and copied, and it gets a card" \
    [ "$(($(files) - before)) $(($(cards) - cards)) $(ui clip | cut -c1-4)" = "1 1 file" ]
  note "the recording: $(newest | sed 's/.*\.//'), clipboard: $(ui clip)"
  ui move $(place 1); sleep 1; corner recording-details; menu; photo recording-menu; ui key 53; sleep 0.4
}

fresh
hotkey 14 1 6144; hotkey 53 32 6144; hotkey 54 4 6144; hotkey 41 15 6144   # ⌃⌥S Settings, ⌃⌥U Unlock Pins, ⌃⌥H Hide / Show All Pins, ⌃⌥R Stop
pref bs_overlayDismissDelay -float 16                      # Never, because pictures take longer than a card stays
pref afterCapture.recording.save -bool true; pref afterCapture.recording.copy -bool true
launch 4
settings
# TextEdit in the middle, a Finder window for files on the left, and TextEdit in front.
mkdir -p "$HOME/Dropped"; open "$HOME/Dropped"; ui wait Finder 400 250 15000 > /dev/null; sleep 0.8
read -r FX FY FW FH <<< "$(window Finder)"; ui drag $((FX + FW * 2 / 3)) $((FY + 12)) $((FW * 2 / 3 + 10)) 60; sleep 0.4
read -r FX FY FW FH <<< "$(window Finder)"; note "Finder window: $FX $FY $FW $FH"
printf 'Notes\n\n' > "$WORK/Notes.txt"; open -a TextEdit "$WORK/Notes.txt"; ui wait TextEdit 300 200 20000 > /dev/null; sleep 1.2
read -r x y w h <<< "$(window TextEdit)"; ui drag $((x + w - 30)) $((y + 12)) $((W / 2 + w / 2 - 30)) $((H / 2 - h / 2 + 12)); sleep 0.4
note "TextEdit window: $(window TextEdit), $(ui front)"; ui key 125 cmd
keys
option_and_trash
swipes
menus
pins
recording
note "TextEdit has: $(text | cut -c1-160)"
ui windows BetterShot > "$OUT/windows.txt"; ui ax tree BetterShot 8 > "$OUT/tree.txt"
alive
note "$WRONG steps went wrong, $SECONDS seconds"
