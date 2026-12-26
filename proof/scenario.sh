#!/bin/bash
# What a person does with preview cards and pins, in the real app: the table in Settings, the details on hover, the card keys
# while another app is in front, Quick Look, Trash, swipes, the right-click menu, a card that is dragged out, a pin with its
# opacity, lock, and way back, and what comes after a recording. Every step waits for what it should cause.
source proof/lib.sh
unset -f cut                                                        # the kit's film helper has the name of a command
defaults write com.apple.dock autohide -bool true; killall Dock     # room for the cards
wallpaper
read -r W H _ <<< "$(ui size)"; note "screen: $(ui size)"
WRONG=0; FILMS=""; GOT=""

photo() { screencapture -x -C "$OUT/$1.png"; }                                # the whole screen, with the pointer
part() { screencapture -x -C -R "$2,$3,$4,$5" "$OUT/$1.png"; }                # name x y width height
corner() { part "$1" $((W - 480)) $((H - 400)) 480 400; }                     # where the cards are
now() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000'; }
state() { echo "$(cards) cards, $(files) files, clipboard: $(ui clip | head -1 | cut -c1-40), $(ui front)"; }
check() {                                                                     # what, then a test that gets a few seconds to come true
  local what="$1" end=$((SECONDS + ${LIMIT:-4})); shift; GOT=""
  while "$@" && { note "ok     $what"; return 0; }; [ $SECONDS -lt $end ]; do sleep 0.1; done
  WRONG=$((WRONG + 1)); note "WRONG  $what. $GOT Now: $(state)"; photo "wrong-$WRONG"; return 1
}
roll() { film "$1" "$2"; FILMS="$FILMS $1"; }                                 # a film that is converted at the end
hotkey() { pref "bs_hotkey_$1" -data "$(printf '{"keyCode":%d,"modifiers":%d,"enabled":true}' "$2" "$3" | xxd -p | tr -d '\n')"; }

deck() { ui windows BetterShot | grep '| Capture overlay' | head -1; }
place() { deck | awk -v n="${1:-1}" '{ print $3 + $5 - 110, $4 + $6 - 85 - (n - 1) * 140 }'; }   # the middle of the n-th newest card
cards() { deck | awk '{ n = $6 < 300 ? 1 : int(($6 - 200) / 140 + 1.5) } END { print n + 0 }'; }
buttons() { ui ax tree BetterShot 14 | grep -c 'AXButton.*"Copy"'; }          # cards that show their buttons
files() { ls "$SAVES" | wc -l | tr -d ' '; }
newest() { ls -t "$SAVES"/* | head -1; }
size() { sips -g pixelWidth -g pixelHeight "$(newest)" | awk '/pixel/ { print $2 }' | xargs; }
large() { ui windows BetterShot | awk '$5 >= 900 && $6 >= 500 { n++ } END { exit !n }'; }        # Quick Look
pin() { ui windows BetterShot | grep -v 'Capture overlay\|sharing status' | awk '$2 == 3 && $5 >= 80 && $6 >= 60 { print $3, $4, $5, $6; exit }'; }
typed() { wc -c < "$WORK/pad.txt" | tr -d ' '; }                              # how much the app in front has got
dropped() { grep -o 'BetterShot_[^/]*\.png' "$WORK/pad.txt" | wc -l | tr -d ' '; }               # files that landed on its text
infront() { ui front | cut -d' ' -f1; }

have() { [ "$(cards)" = "$1" ]; }                                             # so many cards
is() { local answer; answer="$(eval "$1")"; GOT="It is \"$answer\", not \"$2\"."; [ "$answer" = "$2" ]; }                # a command and its answer
not() { ! "$@"; }
typing() { local size; ui key 124; size=$(typed); ui type "x"; check "$1" is typed $((size + 1)); }   # what, then a letter that must reach the app in front, after its selection

capture() {
  local before try start; before=$(cards); start=$(now); ui key 20 cmd,shift
  for try in $(seq 1 120); do [ "$(cards)" -gt "$before" ] && { note "card after $(($(now) - start)) ms"; sleep 0.4; return; }; sleep 0.1; done
  note "NO CARD. Now: $(state)"
}
# Card keys wait until the pointer moved, and it must not end where it began.
SIDE=1
nudge() { local x y; SIDE=$((-SIDE)); read -r x y <<< "$(place "${1:-1}")"; ui move $((x + 14)) $((y + 8)); ui move $((x + 6 * SIDE)) $((y + 4 * SIDE)); sleep 0.3; }
# A right click, then the frame of the menu. `item` gives the middle of a row: how many rows and lines are above it.
menu() {
  local try; ui right "$@"; MX=""
  for try in $(seq 1 40); do
    read -r MX MY MW MH <<< "$(ui windows BetterShot | awk '$2 >= 100 && $5 > 100 && $6 > 150 { print $3, $4, $5, $6; exit }')"
    [ -n "$MX" ] && { sleep 0.4; return; }; sleep 0.1
  done
  note "NO MENU"; return 1
}
item() { echo $((MX + 50)) $((MY + 17 + 24 * $1 + 11 * $2)); }
# The menu that opens beside a row. The one of the row before can still be there. `SUB` is the middle of its first row.
submenu() {
  local try; ui move "$@"; SUB=""
  for try in $(seq 1 100); do
    SUB="$(ui windows BetterShot | awk -v main="$MX" -v row="$2" '$2 >= 100 && $5 > 60 && $3 != main && $4 <= row && $4 + $6 > row { print $3 + 60, $4 + 17; exit }')"
    [ -n "$SUB" ] && { if [ "${STAGE:-}" = retina ]; then sleep 2; else sleep 0.6; fi; return; }
    # Sometimes the menu misses the last movement, or it has closed.
    [ $((try % 20)) = 0 ] && { ui windows BetterShot | awk -v main="$MX" '$2 >= 100 && $3 == main { n++ } END { exit !n }' || menu $(place 1); ui move $(($1 + try / 20 % 2 * 6)) "$2"; }
    sleep 0.1
  done
  note "NO SUBMENU"; return 1
}
tray() {                                                                       # macOS does not always say at once where the item is
  local at="" try
  for try in $(seq 1 12); do
    at=$(ui ax tree BetterShot 4 | grep 'AXMenuBarItem.*"BetterShot"' | tail -1 | sed 's/.*\] //; s/[,x]/ /g' | awk '{ print int($1 + $3 / 2), int($2 + $4 / 2) }')
    [ "${at%% *}" -gt 200 ] 2> /dev/null && break; sleep 0.5
  done; ui click $at; sleep 0.8
}

# --- Settings
settings() {
  local x y w h at try
  ui key 1 ctrl,opt; note "Settings after $(ui wait BetterShot 600 400) ms"; sleep 0.8
  read -r x y w h <<< "$(ui windows BetterShot | awk '$5 >= 600 && $6 >= 400 { print $3, $4, $5, $6; exit }')"
  for page in "Overlay|Close the Card After|settings-cards" "General|After Capture|settings-after-capture"; do
    IFS='|' read -r tab group name <<< "$page"
    ui click $(ui ax center BetterShot "$tab"); sleep 0.6; ui move $((x + w * 2 / 3)) $((y + h * 2 / 3))
    for try in $(seq 1 24); do
      at=$(ui ax center BetterShot "$group" | awk '$2 ~ /^-?[0-9]+$/ { print $2 }'); at=${at:-9999}
      [ "$at" -lt $((y + 110)) ] && break
      ui scroll 0 -45 "" $((at > y + 330 ? 3 : 1)); sleep 0.1
    done
    sleep 0.4; part "$name" "$x" "$y" "$w" "$h"
    [ "$tab" = Overlay ] && { ui click $((x + w - 83)) $(ui ax center BetterShot "Drag" | awk '{ print $2 }')
      check "the switch for Drag is saved" is 'defaults read com.bettershot.app bs_closeCardAfterDrag' 1; }
  done
  ui ax press BetterShot "Copy to clipboard, Recording"; ui ax press BetterShot "Save to folder, Recording"; sleep 0.4
  check "two switches of the Recording column are saved" is 'defaults read com.bettershot.app afterCapture.recording.copy; defaults read com.bettershot.app afterCapture.recording.save' $'1\n1'
  part settings-recording-on "$x" "$y" "$w" "$h"
  ui key 13 cmd; sleep 0.4; ui windows BetterShot | awk '$5 >= 600 { exit 1 }' || ui ax press BetterShot "_XCUI:CloseWindow"
}

# --- Cards
keys() {
  capture; capture; check "two captures make two cards" have 2
  ui move $(place 1); sleep 0.8; corner hover-details
  check "only the card under the pointer shows its buttons" is buttons 1
  local n seen=0; for n in 1 2 3 4 5 6; do ui move $((n * 200)) 995; sleep 0.6; ui move $(place 1); sleep 0.8; [ "$(buttons)" = 1 ] && seen=$((seen + 1)); done
  check "a quick pointer that stops on a card shows its buttons each time" is "echo $seen" 6
  roll keys 28
  nudge 2; ui key 8 cmd; check "⌘C copies the older card under the pointer, and it closes" is 'echo "$(ui clip) $(cards)"' "image 1"
  nudge 1; ui type "Still typing here."; ui key 0 cmd; ui key 8 cmd; sleep 0.5
  check "typing, ⌘A, and ⌘C stay with the app in front" is 'echo "$(ui clip) $(cards) $(cat "$WORK/pad.txt")"' "Still typing here. 1 Still typing here."
  ui key 124; nudge 1; ui key 13 cmd
  check "⌘W closes the card, and not the window of the app in front" is 'echo "$(cards) $(ui windows Pad | grep -c "| Pad")"' "0 1"
  typing "that app still has the keyboard"
  wait "$FILM_PID"
}

quick_look() {
  capture; nudge; ui key 49; note "Quick Look after $(ui wait BetterShot 900 500) ms"; sleep 0.8; photo quick-look
  ui key 49; check "a second Space closes Quick Look" not large; typing "the app in front has the keyboard again after Quick Look"
}

option_and_trash() {
  local before; nudge
  ui click $(ui ax center BetterShot "Copy") opt; sleep 1; check "⌥ and Copy keep the card" is 'echo "$(ui clip) $(cards)"' "image 1"
  typing "a click on a card leaves the keyboard with the app in front"
  before=$(files); nudge; ui key 51 cmd; sleep 1.2; photo trash-question; ui key 53; sleep 1
  check "Escape keeps the capture" is 'echo "$(files) $(cards)"' "$before 1"
  nudge; ui key 51 cmd; sleep 1; ui ax press BetterShot "Move to Trash"
  check "⌘⌫ moves the capture to the Trash" is 'echo "$(files) $(cards)"' "$((before - 1)) 0"
  typing "the app in front has the keyboard again after the question"
}

swipes() {
  capture; capture                                                            # both come up under the resting pointer
  corner hover-new-card; check "a new card takes the pointer from the one that it pushes up" is buttons 1
  roll swipes 13
  ui move $(place 2); sleep 0.3; ui swipe 52 0 12 1100 & sleep 0.75; corner swipe-follows; wait $!; sleep 0.8
  check "a short swipe springs back" have 2
  ui swipe 130 0 12; check "a swipe to the edge closes that card alone" have 1
  ui move $(place 1); ui swipe 0 90 12; check "a swipe down hides the deck" have 0
  tray; photo tray-show-deck; ui ax press BetterShot "Show Capture Deck"; check "Show Capture Deck brings it back" have 1
  wait "$FILM_PID"
}

menus() {
  local before x y
  before=$(size); ui move $(place 1); sleep 0.8; menu $(place 1); note "menu: $MX $MY $MW $MH"; photo card-menu
  submenu $(item 3 0); photo card-menu-open-with
  submenu $(item 10 2); photo card-menu-rotate
  ui click $SUB; LIMIT=40; check "Rotate Left turns the saved file" is size "$(echo "$before" | awk '{ print $2, $1 }')"; LIMIT=4
  sleep 0.8; corner card-turned
  read -r x y <<< "$(place 1)"; ui drag "$x" $((y - 34)) 640 740 "" 1500      # between the buttons, onto the text of the app in front
  check "a card that is dragged out gives its file, and closes" is 'echo "$(dropped) $(cards)"' "1 0"
}

# --- Pins
pins() {
  local x y w h x2 y2 size cards; cards=$(cards)
  capture; printf 'A line of text that lies behind the pinned capture, so that a click can go through to it.' | pbcopy
  ui key 0 cmd; ui key 9 cmd                                                  # over the text from before
  roll pin 38
  nudge; ui key 35 cmd; check "⌘P pins the capture and closes its card" is 'echo "$(cards) $(pin | wc -w | tr -d " ")"' "$cards 4"
  read -r x y w h <<< "$(pin)"; note "pin: $x $y $w $h"; ui move 900 560; sleep 0.6; part pin-hover $((x - 40)) $((y - 60)) $((w + 220)) $((h + 160))
  ui scroll 0 15 "" 6; sleep 0.3; read -r x y w h <<< "$(pin)"; note "after scrolling: $x $y $w $h"
  size=$(typed); ui click 900 560; sleep 0.4; ui type "x"; sleep 0.4
  check "a click gives the pin the keyboard, and the app in front stays there" is 'echo "$(typed) $(infront)"' "$size front=Pad"
  ui key 124; ui key 125 shift; check "arrow keys move the pin by 1 point, and by 10 with ⇧" is 'pin | cut -d" " -f1,2' "$((x + 1)) $((y + 10))"
  part pin-with-keyboard $((x - 40)) $((y - 60)) $((w + 80)) $((h + 120))
  ui key 53; typing "Escape gives the keyboard back to the app in front"
  ui scroll 0 -25 opt 10; sleep 0.4; part pin-opacity $((x - 40)) $((y - 60)) $((w + 80)) $((h + 120))
  menu 900 560; photo pin-menu; ui click $(item 6 1); sleep 0.8; photo pin-locked
  ui click 900 "$PY"; ui type "|"; check "a click and typing go through the locked pin" is 'grep -c "|." "$WORK/pad.txt"' 1; photo pin-click-through
  tray; photo tray-unlock-pins; ui ax press BetterShot "Unlock Pins"; sleep 0.6; ui move 900 570; sleep 0.6
  size=$(typed); ui click 900 570; sleep 0.4; ui type "x"; sleep 0.4
  check "Unlock Pins makes the pin take clicks again" is 'echo "$(typed) $(infront)"' "$size front=Pad"; ui key 53
  ui key 4 ctrl,opt; check "the shortcut hides the pin" is pin ""; ui key 4 ctrl,opt; check "and shows it" is 'pin | wc -w | tr -d " "' 4
  size=$(dropped); read -r x2 y2 _ <<< "$(pin)"; ui move 900 560; sleep 0.4; ui drag $((x2 + 13)) $((y2 + 13)) 640 740 "" 1500
  check "the handle drags the pin out as a file" is dropped $((size + 1)); photo pin-dropped
  ui middle 900 560; check "a middle click closes the pin" is pin ""
  wait "$FILM_PID"
}

# A pin that has the keyboard, a dialog of it, and then the app in front again.
pin_dialog() {
  local before; capture; nudge; ui key 35 cmd; sleep 1; ui move 900 560; ui click 900 560; sleep 0.4; menu 900 560
  before=$(others); ui click $(item 1 0); LIMIT=15; check "Save As of a pin opens" appeared "$before"; LIMIT=4; sleep 1.5; photo pin-save-as; ui key 53; sleep 1
  typing "the app in front has the keyboard again after a dialog of a pin"; ui middle 900 560
}

# --- A recording, with Copy and Save on in its column of the table
recording() {
  local files cards try start; files=$(files); cards=$(cards)
  ui key 23 cmd,shift; ui wait BetterShot 500 100 > /dev/null; sleep 0.8; photo recording-options
  ui ax press BetterShot "Display - record the whole screen" || ui key 36      # with two displays this button is a menu, and Return takes this display
  sleep 4; for try in $(seq 1 300); do ui ax tree BetterShot | grep -q 'Stop and save recording, [0-9:]*[1-9]' && break; sleep 0.2; done      # not while it is preparing
  photo recording-runs; typing "letters reach the app in front during a recording"; start=$(now); ui key 15 ctrl,opt
  for try in $(seq 1 1500); do [ "$(files)" -gt "$files" ] && break; sleep 0.2; done; note "saved $(($(now) - start)) ms after Stop"
  check "a recording is saved and copied, and it gets a card" is 'echo "$(files) $(cards) $(ui clip | cut -c1-4)"' "$((files + 1)) $((cards + 1)) file"
  note "the recording: $(newest | sed 's/.*\.//'), clipboard: $(ui clip | head -1)"
  typing "and after it, while two cards are there"
  ui move $(place 1); sleep 1.2; corner recording-details; menu $(place 1); photo recording-menu; ui key 53; sleep 0.4
}

# Dialogs of macOS, which other processes may draw. A step that never saw its dialog proves nothing, so it counts as wrong.
others() { ui windows | awk '$5 >= 120 && $6 >= 60 { print $1 }' | sort; }    # the windows of every app, by number
appeared() { [ -n "$(comm -13 <(echo "$1") <(others))" ]; }                   # a window that was not among those
dialog() {                                                                    # name, rows and lines above its entry in the menu, picture
  local before; ui move $(place 1); sleep 0.4
  menu $(place 1) || { WRONG=$((WRONG + 1)); return; }
  before=$(others); ui click $(item "$2" "$3"); LIMIT=15
  check "$1 opens" appeared "$before"; local seen=$?; LIMIT=4; sleep 1.5
  if [ "$1" = Print ]; then                                                   # the first time, macOS asks before it looks for printers
    sleep 2; ui ax press UserNotificationCenter Allow > /dev/null && { note "macOS asked about the local network"; sleep 1
      # That question took the keyboard from the dialog, and a click on its title gives it back.
      ui click $(ui windows BetterShot | awk '$5 >= 600 && $6 >= 500 { print int($3 + $5 / 2), $4 + 12; exit }'); sleep 0.5; }
  fi
  photo "$4"
  [ $seen = 0 ] || sample "$APP_PID" 1 -file "$OUT/$4.txt" > /dev/null 2>&1
  ui key 53; sleep 1; [ $seen = 0 ] && typing "the app in front has the keyboard again after $1"
}
# The deck had the keyboard for the share menu. macOS must not give it back to the deck when another window goes away.
with_cards() {
  ui key 23 cmd,shift; ui wait BetterShot 500 100 > /dev/null; sleep 0.8; ui key 53; sleep 0.6
  typing "the app in front has the keyboard again after Escape in the capture bar, while cards are there"
  capture; nudge; ui key 35 cmd; sleep 1; ui move 900 560; ui click 900 560; sleep 0.6; ui key 53; sleep 0.6
  typing "and after Escape in a pin"; ui middle 900 560
}
dialogs() { capture; dialog "Save As" 2 0 "$1-save-as"; dialog Print 9 1 "$1-print"; dialog Share 8 1 "$1-share"; }

fresh
hotkey 14 1 6144; hotkey 53 32 6144; hotkey 54 4 6144; hotkey 41 15 6144   # ⌃⌥S Settings, ⌃⌥U Unlock Pins, ⌃⌥H Hide / Show All Pins, ⌃⌥R Stop
pref bs_overlayDismissDelay -float 16                      # Never, because pictures take longer than a card stays
launch 4; BEGIN=$SECONDS
settings
pad 600 380 720 400; PY=$((380 + 32 + 14))                 # the first line of its text lies behind the pin
keys
quick_look
option_and_trash
swipes
menus
pins
pin_dialog
dialogs before
recording
dialogs after
with_cards
ui windows BetterShot > "$OUT/windows.txt"
alive
note "$WRONG steps went wrong, $((SECONDS - BEGIN)) seconds"
JOBS=""
for name in $FILMS; do
  { avconvert --source "$WORK/$name.mov" --output "$OUT/$name.mp4" --preset Preset1280x720 --replace > /dev/null || cp "$WORK/$name.mov" "$OUT/"; } &
  JOBS="$JOBS $!"
done
wait $JOBS
[ "$WRONG" = 0 ]
