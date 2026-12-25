#!/bin/bash
# Finds out after which steps the keyboard does not come back, what a drag brings, and when a copied file is lost.
source proof/lib.sh
unset -f cut
defaults write com.apple.dock autohide -bool true; killall Dock
ui wallpaper "$PWD/Resources/Onboarding/coast.png"
read -r W H _ <<< "$(ui size)"; note "screen: $(ui size)"
swiftc proof/pictures.swift -o "$WORK/pictures" && "$WORK/pictures" draw "$(mkdir -p /tmp/pictures; echo /tmp/pictures)"
photo() { screencapture -x -C "$OUT/$1.png"; }
corner() { screencapture -x -C -R "$((W - 480)),$((H - 400)),480,400" "$OUT/$1.png"; }
hotkey() { pref "bs_hotkey_$1" -data "$(printf '{"keyCode":%d,"modifiers":%d,"enabled":true}' "$2" "$3" | xxd -p | tr -d '\n')"; }
deck() { ui windows BetterShot | grep '| Capture overlay' | head -1; }
place() { deck | awk -v n="${1:-1}" '{ print $3 + $5 - 110, $4 + $6 - 85 - (n - 1) * 140 }'; }
cards() { deck | awk '{ n = $6 < 300 ? 1 : int(($6 - 200) / 140 + 1.5) } END { print n + 0 }'; }
buttons() { ui ax tree BetterShot 14 | grep -c 'AXButton.*"Copy"'; }
typed() { wc -c < "$WORK/pad.txt" | tr -d ' '; }
capture() { local try before; before=$(cards); ui key 20 cmd,shift; for try in $(seq 1 120); do [ "$(cards)" -gt "$before" ] && break; sleep 0.1; done; sleep 0.6; }
SIDE=1
nudge() { local x y; SIDE=$((-SIDE)); read -r x y <<< "$(place "${1:-1}")"; ui move $((x + 14)) $((y + 8)); ui move $((x + 6 * SIDE)) $((y + 4 * SIDE)); sleep 0.3; }
say() { echo "SCENARIO $*" >> "$OUT/app.log"; note "$*"; }
LOST=0
answer() { local before; before=$(typed); ui type "x"; sleep 0.4; LOST=0; [ "$(typed)" -gt "$before" ] || LOST=1; say "$1: a letter $([ $LOST = 0 ] && echo arrives || echo "IS LOST"), $(ui front)"; }
question() { nudge "${1:-1}"; ui key 51 cmd; sleep 1; ui key 53; sleep 1; }
again() { quit; pref probeWay -int "${1:-0}"; launch 3; ui click 960 396; sleep 0.5; }      # a new start, and the title bar of the pad

fresh
pref ApplePersistenceIgnoreState -bool true; pref bs_overlayDismissDelay -float 16
hotkey 17 14 768; hotkey 14 1 6144                    # ⌘⇧E Edit Clipboard Image, ⌃⌥S Settings
launch 4
pad 600 380 720 400; note "$(ui front)"

say "--- what is on the clipboard after the copying program ended"
for way in copy copy copy copy-and-wait copy-and-wait copy-and-wait; do
  for file in Report Uneven; do note "$way $file: $("$WORK/pictures" $way "/tmp/pictures/$file.png"), then $("$WORK/pictures" types), and a second later $(sleep 1; "$WORK/pictures" types)"; done
done
for file in Report Overview; do
  cp /tmp/pictures/Report.png /tmp/pictures/Overview.png; "$WORK/pictures" copy-and-wait "/tmp/pictures/$file.png" > /dev/null; ui key 14 cmd,shift; sleep 6
  ui windows BetterShot | awk '$5 >= 600 && $6 >= 400 { f = 1 } END { exit !f }' && { say "THE EDITOR OPENED for $file"; ui key 13 cmd; sleep 1; } || { say "NO EDITOR for $file"; photo "no-editor-$file"; }
done

none() { :; }
option_click() { nudge; ui click $(ui ax center BetterShot "Copy") opt; sleep 1; }
plain_click() { capture; nudge 1; ui click $(ui ax center BetterShot "Copy"); sleep 1; }
quick_look() { nudge; ui key 49; ui wait BetterShot 900 500 > /dev/null; sleep 0.8; ui key 49; sleep 1; }
settings_window() { ui key 1 ctrl,opt; ui wait BetterShot 600 400 > /dev/null; sleep 1; ui key 13 cmd; sleep 1; ui click 960 396; sleep 0.5; }
two_questions() { question; }
trash_one() { nudge; ui key 51 cmd; sleep 1; ui ax press BetterShot "Move to Trash"; sleep 1; capture; }
FAILED=""
for step in none option_click plain_click quick_look settings_window two_questions trash_one; do
  again; say "--- after $step"; capture; $step; answer "after $step, before the question"; question; answer "after $step and a question"
  [ $LOST = 1 ] && { FAILED="$FAILED $step"; photo "lost-after-$step"; }
done
say "the keyboard is lost after:${FAILED:- nothing}"

say "--- the order of the card scenario"
again; capture; quick_look; answer "after Quick Look"; option_click; answer "after the click with ⌥"
question; answer "after Escape"; nudge; ui key 51 cmd; sleep 1; ui ax press BetterShot "Move to Trash"; sleep 1.3; answer "after Move to Trash"

for step in $(echo $FAILED | cut -d' ' -f1-2); do
  for way in 1 2 3 4 6 7; do again $way; capture; $step; question; answer "way $way after $step"; done
done

say "--- a card dragged onto the pad"
again; for close in false true; do
  pref bs_closeCardAfterDrag -bool $close; capture; read -r x y <<< "$(place 1)"
  ui drag "$x" $((y - 34)) 640 740 "" 1500; sleep 1; say "closes after a drag: $close, cards: $(cards), text: $(tail -c 120 "$WORK/pad.txt")"; photo "dropped-$close"
done

say "--- the buttons"
again; ui move 300 300; capture; say "one card, the pointer far away: $(buttons) show buttons"; corner buttons-1
capture; say "two cards, the pointer far away: $(buttons) show buttons"
ui move $(place 1); sleep 1; say "on the newest: $(buttons)"; ui move $(place 2); sleep 1; say "on the older: $(buttons)"; corner buttons-2

say "--- Save As"
again; capture; ui move $(place 1); sleep 0.8; ui right $(place 1); sleep 1
read -r MX MY _ <<< "$(ui windows BetterShot | awk '$2 >= 100 && $5 > 100 && $6 > 150 { print $3, $4, $5, $6; exit }')"
ui click $((MX + 50)) $((MY + 17 + 48))
for try in $(seq 1 10); do sleep 8; grep -q "save panel result" "$OUT/app.log" && break; done
say "the first Save As has its answer after about $((try * 8)) s"; sleep 1; corner after-save-as; answer "after Save As"
ui move 300 300; ui move $(place 1); sleep 0.8; ui right $(place 1); sleep 1; ui click $((MX + 50)) $((MY + 17 + 48)); sleep 6; photo save-as-again; ui key 53; sleep 2; answer "after the second Save As"
alive
