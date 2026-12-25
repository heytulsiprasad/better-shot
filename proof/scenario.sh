#!/bin/bash
# The output options in the real app, set with clicks in Settings: a window on the desktop wallpaper and the same capture in the
# editor, ⇧ while clicking, the pointer, the menu bar, desktop icons, the name panel, and WebP and HEIC files.
. proof/lib.sh
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }                 # seconds, command
# The icon service of GitHub's Intel Macs stops at every icon, and the Finder with it. Without the service there are plain icons.
agent="gui/$UID/com.apple.iconservices.iconservicesagent"
limit 20 launchctl bootout "$agent"; limit 20 launchctl disable "$agent"
defaults write com.apple.dock autohide -bool true; killall Dock     # room for the wallpaper
wallpaper
read -r W H BAR S <<< "$(ui size)"; S=${S%.*}; note "screen: $(ui size)"
px() { echo $(($1 * S)) $(($2 * S)); }                              # points to pixels
WRONG=0; PX=900; PY=470                                             # a place in the window of the other app

photo() { screencapture -x -C "$OUT/$1.png"; }                      # the whole screen, with the pointer
part() { screencapture -x -C -R "$2,$3,$4,$5" "$OUT/$1.png"; }      # name x y width height
check() {                                                           # what, then a test that gets a few seconds to come true
  local what="$1" try; shift
  for try in $(seq 1 20); do "$@" && { note "ok     $what"; return 0; }; sleep 0.1; done
  WRONG=$((WRONG + 1)); note "WRONG  $what. Now: $(files) files, the newest is $(basename "$(newest)") with $(size "$(newest)"), $(ui front)"; photo "wrong-$WRONG"; return 1
}
is() { [ "$(eval "$1")" = "$2" ]; }                                 # a command and its answer
hotkey() { pref "bs_hotkey_$1" -data "$(printf '{"keyCode":%d,"modifiers":%d,"enabled":true}' "$2" "$3" | xxd -p | tr -d '\n')"; }
setting() { defaults read com.bettershot.app "$1" 2>/dev/null; }
files() { ls "$SAVES" | wc -l | tr -d ' '; }
newest() { ls -t "$SAVES"/* 2>/dev/null | head -1; }
size() { sips -g pixelWidth -g pixelHeight "$1" 2>/dev/null | awk '/pixel/ { print $2 }' | xargs; }
# The middle of the first element with that role and name. The menu bar has an Edit too.
role() { ui ax tree BetterShot 26 | grep -E "($1) .*\"$2\"" | "${3:-head}" -1 | sed 's/.*\] //; s/[,x]/ /g' | awk '{ print int($1 + $3 / 2), int($2 + $4 / 2) }'; }
press() { local at; at=$(role "$1" "$2"); [ -n "$at" ] || { WRONG=$((WRONG + 1)); note "NOT FOUND: $1 $2"; return 1; }; ui click $at; sleep "${3:-0.5}"; }

# --- Settings
settings() {                                                        # the height of its page in the sidebar, and a row to scroll to
  local at try
  ui windows BetterShot | awk '$5 >= 700 && $6 >= 500 { f = 1 } END { exit !f }' || { ui key 1 ctrl,opt; ui wait BetterShot 700 500 > /dev/null || note "NO SETTINGS"; sleep 1; }
  read -r X Y SW SH <<< "$(ui windows BetterShot | awk '$5 >= 700 && $6 >= 500 { print $3, $4, $5, $6; exit }')"
  ui click $((X + 78)) $((Y + $1)); sleep 0.8; ui move $((X + SW * 2 / 3)) $((Y + SH * 2 / 3))
  for try in $(seq 1 24); do
    at=$(ui ax center BetterShot "$2" | awk '{ print $2 }'); [ "${at:-9999}" -lt $((Y + 300)) ] 2>/dev/null && break
    ui scroll 0 -45 "" 3; sleep 0.12
  done
  sleep 0.4
}
# The switches of this page say nothing about themselves, so they are clicked where they stand: in the row of their label.
row() { ui ax center BetterShot "$1" | awk '{ print $2 }'; }
flip() { ui click $((X + 737)) $(($(row "$1") + $2)); sleep 0.6; }   # label, how far below the middle of the label
format() { ui click $((X + $1)) $(($(row "Save as") + 24)); sleep 0.6; }   # PNG 502, JPEG 560, HEIC 617, AVIF 673, WebP 730
page() { ui move $((X + SW / 2)) $((Y + SH - 12)); sleep 0.5; part "$1" "$X" "$Y" "$SW" "$SH"; }
close() { ui key 13 cmd; sleep 0.6; }

# --- Captures. Each one is saved by itself, and its file goes into the evidence.
saved() {                                                           # name, the number of files before
  local try; for try in $(seq 1 100); do [ "$(files)" -gt "$2" ] && break; sleep 0.1; done
  FILE=$(newest); note "$1: $(basename "$FILE"), $(size "$FILE"), $(sips -g format "$FILE" | awk '/format/ { print $2 }'), $(stat -f %z "$FILE") bytes"
  case "$FILE" in *.png) cp "$FILE" "$OUT/$1.png" ;; *) sips -s format png "$FILE" --out "$OUT/$1.png" > /dev/null 2>&1 || cp "$FILE" "$OUT/" ;; esac
}
deck() { ui key 8 ctrl,opt; sleep 0.5; }                            # closes the cards
full() { local before; before=$(files); ui key 20 cmd,shift; saved "$1" "$before"; }
window() {                                                          # name, shift
  local before; before=$(files); deck
  ui key 13 ctrl,opt; sleep 2; ui move $((PX + 40)) $((PY + 20)); ui move $PX $PY; sleep 0.5; [ -n "$PICKER" ] && photo "$PICKER"
  if [ -n "$2" ]; then ui hold "$2" 1500 & sleep 0.4; ui click $PX $PY "$2"; wait $!; else ui click $PX $PY; fi
  saved "$1" "$before"
}

fresh
hotkey 14 1 6144; hotkey 3 13 6144; hotkey 52 8 6144; hotkey 65 2 6144   # ⌃⌥S Settings, ⌃⌥W Capture Window, ⌃⌥C Close, ⌃⌥D Desktop Icons
pref ApplePersistenceIgnoreState -bool true; pref bs_overlayDismissDelay -float 16
rm -f "$HOME"/Desktop/*
for name in Invoice Receipt Budget Holiday; do cp Resources/Onboarding/screenshot-demo.png "$HOME/Desktop/$name.png"; done
killall Finder; swiftc -O proof/icons.swift -o "$WORK/Icons"; sleep 3
if limit 6 "$WORK/ui" ax tree Finder 8 > "$OUT/finder.txt" && grep -q Invoice "$OUT/finder.txt"; then note "the Finder shows the desktop icons"; else
  note "the Finder of this Mac shows no desktop icons, so a window at their level stands in for them"
  "$WORK/Icons" Invoice Receipt Budget Holiday > /dev/null 2>&1 & ICONS=$!; sleep 1.5
fi
photo 00-desktop
launch 4; BEGIN=$SECONDS
pad 520 250 760 440
ui type "Quarterly plan: ship the new export options, then write the guide."

note "everything is off in a new install"
ui move 960 900; full 01-before
check "a fullscreen capture shows the whole display" is 'size "$FILE"' "$(px $W $H)"
deck; window 02-window-plain
check "a window capture is as large as its window" is 'size "$FILE"' "$(px 760 440)"

note "Settings, Capture"
settings 164 "Keep the window’s shadow"; page 03-settings-capture
press AXPopUpButton Background; photo 03-settings-background-menu; press AXMenuItem "Desktop wallpaper"
for name in "Include the pointer" "Leave out the menu bar" "Hide desktop icons while capturing"; do press "AXCheckBox|AXSwitch" "$name"; done
page 03-settings-capture-on
check "the clicks are saved" is 'for key in bs_windowBackground bs_includesPointer trimFullscreenMenuBar bs_hidesDesktopIconsWhileCapturing; do setting $key; done | xargs' "wallpaper 1 1 1" ||
  { pref bs_windowBackground wallpaper; for key in bs_includesPointer trimFullscreenMenuBar bs_hidesDesktopIconsWhileCapturing; do pref $key -bool true; done; }
close

note "a window on the desktop wallpaper"
PICKER=04-picker window 04-window-on-wallpaper; sleep 0.6; photo 04-card
ui move $((W - 110)) $((H - 100)); sleep 0.8; photo 04-card-hover
press AXButton Edit 0; note "editor after $(ui wait BetterShot 900 600) ms"; sleep 2.5; photo 05-editor
ui ax press BetterShot Background; sleep 1; photo 05-editor-background
close

note "the same with ⇧"
window 06-window-with-shift shift

note "the pointer, the menu bar, and the desktop icons"
deck; ui move 960 900; sleep 0.4; full 07-after
check "the menu bar is gone" is 'size "$FILE"' "$(px $W $((H - BAR)))"
part 07-screen-after 0 0 "$W" "$H"
deck; ui key 2 ctrl,opt; sleep 3; photo 08-icons-hidden
ui click $(role AXMenuBarItem BetterShot tail); sleep 1; photo 08-tray; ui ax press BetterShot "Show Desktop Icons"; sleep 1; photo 08-icons-back

note "Settings, General"
settings 132 "Ask for a name"; flip "Ask for a name" 9; page 09-settings-name
settings 132 "Save as"; page 09-settings-format; format 730; page 09-settings-webp
check "the clicks are saved" is 'setting bs_asksForName; setting bs_exportFormat' $'1\nwebp' || { pref bs_asksForName -bool true; pref bs_exportFormat webp; }
close

note "the name panel"
name_panel() { ui key 20 cmd,shift; note "panel after $(for try in $(seq 1 60); do ui ax center BetterShot "Screenshot name" > /dev/null && break; sleep 0.1; done; echo "$try tries")"; sleep 1.2; }
film name-panel 24
before=$(files); name_panel; photo 10-name-panel
for try in 1 2 3; do                                                          # a slow Mac loses a letter now and then
  ui type "Quarterly report"; sleep 0.6; ui ax tree BetterShot 14 | grep -q '"Quarterly report"' && break; note "typed again"; ui key 0 cmd
done
photo 10-name-typed; ui key 36; saved 11-name-saved "$before"
check "Return saves under the name that was typed" is 'basename "$FILE"' "Quarterly report.webp"
deck; before=$(files); name_panel; ui type "Never mind"; sleep 0.4; ui key 53; saved 11-name-cancelled "$before"
check "Escape saves under the suggested name" is 'basename "$FILE" | sed "s/[0-9]//g"' "BetterShot_-----.webp"
deck; before=$(files); name_panel; press AXButton Discard 1.5; photo 11-name-discarded
check "Discard saves nothing" is files "$before"
note "in the Trash: $(ls "$HOME/.Trash" 2>/dev/null | xargs)"
cut

note "HEIC"
pref bs_asksForName -bool false; settings 132 "Save as"; format 617; page 12-settings-heic; close
[ "$(setting bs_exportFormat)" = heic ] || { note "WRONG  the click on HEIC is not saved"; WRONG=$((WRONG + 1)); pref bs_exportFormat heic; }
deck; full 12-heic
check "the file is HEIC" is 'basename "$FILE" | sed "s/.*\.//"; sips -g format "$FILE" | awk "/format/ { print \$2 }"' $'heic\nheic'

note "one pixel per point"
settings 132 "Retina screenshots at 1x size"; format 502; flip "Retina screenshots at 1x size" 16; page 13-settings-1x; close
check "the clicks are saved" is 'setting bs_reducesRetinaTo1x; setting bs_exportFormat' $'1\npng' || { pref bs_reducesRetinaTo1x -bool true; pref bs_exportFormat png; }
deck; full 13-1x
check "the file has one pixel for every point, and says so" is 'size "$FILE"; sips -g dpiWidth "$FILE" | awk "/dpi/ { print int(\$2 + 0.5) }"' "$W $((H - BAR))"$'\n72'
ui move $((W - 110)) $((H - 100)); sleep 0.8; press AXButton Edit 0; ui wait BetterShot 900 600 > /dev/null; sleep 2.5; photo 13-editor-1x; close

ls -l "$SAVES" | awk 'NR > 1 { print $5, $9, $10, $11 }' > "$OUT/files.txt"
ui windows > "$OUT/windows.txt"; ui ax tree BetterShot 8 > "$OUT/tree.txt"
alive
[ -n "${ICONS:-}" ] && kill "$ICONS" 2> /dev/null
note "$WRONG steps went wrong, $((SECONDS - BEGIN)) seconds"
[ "$WRONG" = 0 ]
