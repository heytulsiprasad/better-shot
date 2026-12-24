#!/bin/bash
# Who has the keyboard when the selector opens? The same steps with the app before and after the fix, and nobody clicks.
# Then a sideways scrolling capture of a wide page in Safari. ProofLog.swift writes the app's own view into app.log.
source proof/lib.sh
ROOT="$OUT"; H=1080
photo() { screencapture -x -C "$OUT/$1.png"; }                       # with the pointer
use() { APP="$PWD/apps/$1/BetterShot.app"; OUT="$ROOT/$2"; mkdir -p "$OUT"; note "== $2, the app $1 the fix"; }
restart() { quit; launch 3; }
open_selector() {  # ⌘⇧4. OPENED is the time until its window was there.
  [ -z "$(ui windows BetterShot | awk '$5 >= 1900 && $6 >= 1000')" ] || { note "    a selector was still open"; restart; }
  ui key 21 cmd,shift; OPENED=$(ui wait BetterShot 1900 1000 4000); sleep 0.7
}
closed() { ui gone BetterShot 1900 1000 "${1:-2500}"; }
area() { pref bs_lastRegionRect -string "{{$1, $2}, {$3, $4}}"; }    # measured from the lower left corner
newest() { ls -t "$SAVES"/*.png 2>/dev/null | head -1; }
size() { sips -g pixelWidth -g pixelHeight "$1" | awk '/pixel/ { print $2 }' | xargs; }
result() {  # waits for a picture that is newer than $1
  for try in $(seq 1 "${2:-20}"); do sleep 0.25; [ -n "$(newest)" ] && [ "$(newest)" != "$1" ] && { newest; return; }; done
}

# escape <what happened before>
escape() {
  local gone; open_selector; ui key 53; gone=$(closed)
  note "$(printf '%-36s opened after %3s ms, Escape closed it after: %s ms' "$1" "$OPENED" "$gone")"
  case "$gone" in not*) photo "stuck-${1// /-}"; ui drag 600 400 900 600; ui key 53; note "    after a drag, Escape closed it after: $(closed) ms"; return 1;; esac
}

keyboard() {
  fresh; launch 4
  escape "first use"; escape "second use"
  ui key 20 cmd,shift; ui wait BetterShot 100 100 8000 600 > /dev/null; sleep 1; escape "with a card on screen"
  ui key 4 cmd,shift; ui wait BetterShot 1900 200 3000 > /dev/null; sleep 0.7; escape "over the open history bar"
  case "$(ui gone BetterShot 1900 200 1000)" in not*) note "    the history bar is still open"; ui key 53; ui gone BetterShot 1900 200 2000 > /dev/null;; esac
  ui key 4 cmd,shift; ui wait BetterShot 1900 200 3000 > /dev/null; sleep 0.7
  ui key 53; ui gone BetterShot 1900 200 2000 > /dev/null; escape "right after the history bar closed"
  quit; area 400 500 300 200; launch 4

  local last gone picture; last=$(newest); open_selector; photo area
  ui key 124; ui key 124; ui key 126 shift; sleep 0.3; photo area-after-arrows; ui key 36; gone=$(closed)
  picture=$(result "$last")
  note "right, right, ⇧up, Return: closed after $gone ms, area $(defaults read com.bettershot.app bs_lastRegionRect) (was {{400, 500}, {300, 200}}), picture ${picture:+$(size "$picture")}"
  case "$gone" in not*) restart;; esac
}

more() {
  local last picture gone
  last=$(newest); open_selector; ui key 48; ui type 400; sleep 0.3; photo typed; ui key 36; sleep 0.3; ui key 36; gone=$(closed)
  picture=$(result "$last"); note "Tab, 400, Return, Return: closed after $gone ms, picture ${picture:+$(size "$picture")} (expected 400 200)"
  local up="NO WINDOW SELECTOR"; open_selector; ui key 49; gone=$(closed)
  for try in $(seq 1 15); do pgrep -f 'screencapture -i.* -w' > /dev/null && { up="the window selector of macOS is up"; break; }; sleep 0.2; done
  note "Space: closed after $gone ms, $up"; sleep 0.5; ui key 53; sleep 0.7
  open_selector; ui move 760 300; photo crosshair; ui hold cmd 1800 & sleep 0.8; photo magnifier; wait $!; ui key 53; note "magnifier: closed after $(closed) ms"
  # A person still holds the shortcut when the selector opens. Its ⌘ must not show the magnifier.
  local command shift; ui hold cmd 3000 & command=$!; ui hold shift 3000 & shift=$!; sleep 0.3; open_selector; photo shortcut-still-held; wait $command $shift
  ui hold cmd 1500 & command=$!; sleep 0.7; photo command-again; wait $command; ui key 53; note "held shortcut: closed after $(closed) ms"

  # The app in front gets its focus back before the picture is taken: its title bar must have colored buttons.
  echo "" > "$WORK/note.txt"; open -a TextEdit "$WORK/note.txt"; ui wait TextEdit 300 200 20000 > /dev/null; sleep 2
  read -r _ _ x y w h _ <<< "$(ui windows TextEdit | awk '$2 == 0 && $5 > 300' | head -1)"; note "TextEdit is at $x,$y with $w x $h"
  quit; area "$x" $((H - y - 120)) 320 120; launch 4; last=$(newest)
  ui click $((x + w / 2)) $((y + h / 2)); sleep 0.5; open_selector; photo over-textedit; ui key 36; closed > /dev/null
  picture=$(result "$last"); cp "$picture" "$OUT/title-bar.png"; ui type "typed after the capture"; sleep 0.7
  note "in front after the capture: $(ui front); TextEdit has: $(ui ax tree TextEdit 8 | grep AXTextArea | cut -c1-120)"
  photo after-the-capture

  # Over an app in full screen.
  ui key 3 ctrl,cmd; sleep 3; escape "over a full screen app" || true; open_selector; photo full-screen; ui key 53; closed > /dev/null; ui key 3 ctrl,cmd; sleep 2.5

  # The recording area uses the same selector.
  ui key 23 cmd,shift; sleep 1.5; ui ax press BetterShot "Area - drag to select the region to record"; note "recording area opened after $(ui wait BetterShot 1900 1000 4000) ms"
  sleep 0.7; photo recording-area; ui key 53; note "recording area: Escape closed it after $(closed) ms"
  pkill -x TextEdit; alive
}

# A table of 60 columns and 7,200 points, with a first column that stays.
wide_page() {
  python3 - <<'PY'
words = "Amber Birch Cedar Delta Ember Fjord Grove Harbor Island Juniper Kelp Lagoon Maple".split()
rows = "".join("<tr><th>Row %d</th>%s</tr>" % (r, "".join(
    "<td style='background:hsl(%d,60%%,%d%%)'>%s %d</td>" % (c * 47 % 360, 88 - r % 3 * 4, words[(c * 5 + r * 7) % 13] if r else "Column", c if not r else c * 37 % 97 * 10 + r)
    for c in range(1, 60))) for r in range(16))
print("<!doctype html><meta charset=utf-8><title>Wide table</title><style>body{margin:0}table{border-spacing:0;table-layout:fixed;width:7200px}"
      "td,th{width:120px;height:44px;box-sizing:border-box;padding:0 10px;border:1px solid #ccd;font:15px -apple-system;text-align:left}"
      "th{position:sticky;left:0;background:#1d2433;color:#fff}</style><table>" + rows + "</table>")
PY
}
sideways() {
  wide_page > "$WORK/wide.html"; open -a Safari "$WORK/wide.html"; ui wait Safari 600 400 30000 > /dev/null; sleep 5
  read -r _ _ x y w h _ <<< "$(ui windows Safari | awk '$2 == 0 && $5 > 600' | head -1)"; note "Safari is at $x,$y with $w x $h"
  local width=$((w - 120)) height=$((h - 260)); [ $width -gt 900 ] && width=900; [ $height -gt 420 ] && height=420
  local left=$((x + 60)) top=$((y + 170)); note "area $left,$top with $width x $height"
  fresh; pref bs_hotkey_26 -data "$(printf '{"keyCode":1,"modifiers":768,"enabled":true}' | xxd -p | tr -d '\n')"   # ⌘⇧S
  area $left $((H - top - height)) $width $height; launch 4
  ui key 1 cmd,shift; ui wait BetterShot 1900 1000 4000 > /dev/null; sleep 0.7; ui move $((left + width / 2)) $((top + height / 2)); photo selector; ui key 36; closed > /dev/null; sleep 1.5
  local last; last=$(newest); photo session; ui scroll -60 0 "" 5; sleep 1.5; photo first-strip
  ui ax press BetterShot "Start Automatic Scrolling" || note "NO BUTTON FOR AUTO SCROLL"; sleep 2.5; photo auto-scroll
  local picture; picture=$(result "$last" 240); [ -n "$picture" ] && cp "$picture" "$OUT/result.png"
  note "sideways capture: picture ${picture:+$(size "$picture")} (page 7200 wide, area $width x $height)"; sleep 1; photo end
  [ -z "$picture" ] && { ui ax tree BetterShot 6 | tee "$OUT/tree.txt" | head -20; ui key 53; }
  alive
}

use before before; keyboard
use after after; keyboard; more
use after sideways; sideways
quit; pkill -x Safari
grep -h "proof\]" "$ROOT"/{before,after}/app.log | head -150
