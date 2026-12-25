#!/bin/bash
# The region selector and scrolling capture in both directions in the real app, with real keys and a real pointer.
# ProofLog.swift writes the app's own view into app.log.
source proof/lib.sh
ROOT="$OUT"; H=1080
photo() { screencapture -x -C "$OUT/$1.png"; }                       # with the pointer
part() { OUT="$ROOT/$1"; mkdir -p "$OUT"; note "== $1"; }
restart() { quit; launch 3; }
selector() { ui windows BetterShot | awk '$5 >= 1900 && $6 >= 1000'; }  # nothing while it is closed
open_selector() {  # ⌘⇧4. OPENED is the time until its window was there.
  [ -z "$(selector)" ] || { note "    a selector was still open"; restart; }
  ui key 21 cmd,shift; OPENED=$(ui wait BetterShot 1900 1000 4000); sleep 0.7
  [ "$(ui modifiers)" = none ] || note "    MODIFIERS ARE STILL DOWN: $(ui modifiers)"
}
closed() { ui gone BetterShot 1900 1000 "${1:-2500}"; }
area() { pref bs_lastRegionRect -string "{{$1, $2}, {$3, $4}}"; }    # measured from the lower left corner
newest() { ls -t "$SAVES"/*.png 2>/dev/null | head -1; }
size() { sips -g pixelWidth -g pixelHeight "$1" | awk '/pixel/ { print $2 }' | xargs; }
result() {  # waits for a picture that is newer than $1
  for try in $(seq 1 "${2:-20}"); do sleep 0.25; [ -n "$(newest)" ] && [ "$(newest)" != "$1" ] && { sleep 0.3; newest; return; }; done
}
shape() { local picture; picture=$(result "$@"); [ -n "$picture" ] && size "$picture" || echo "NO PICTURE"; }

# escape <what happened before> [modifiers that are held with it]
escape() {
  local gone; open_selector; ui key 53 "${2:-}"; gone=$(closed)
  note "$(printf '%-36s opened after %3s ms, Escape closed it after: %s ms' "$1" "$OPENED" "$gone")"
  case "$gone" in not*) photo "stuck-${1// /-}"; ui drag 600 400 900 600; ui key 53; note "    after a drag, Escape closed it after: $(closed) ms"; return 1;; esac
}

keyboard() {
  part keyboard; fresh; launch 4
  escape "first use"; escape "second use"; escape "with Command and Shift held" cmd,shift
  ui key 20 cmd,shift; ui wait BetterShot 100 100 8000 600 > /dev/null; sleep 1; escape "with a card on screen"
  ui key 4 cmd,shift; ui wait BetterShot 1900 200 3000 > /dev/null; sleep 0.7; escape "over the open history bar"
  case "$(ui gone BetterShot 1900 200 1000)" in not*) note "    the history bar is still open"; ui key 53; ui gone BetterShot 1900 200 2000 > /dev/null;; esac
  ui key 4 cmd,shift; ui wait BetterShot 1900 200 3000 > /dev/null; sleep 0.7
  ui key 53; ui gone BetterShot 1900 200 2000 > /dev/null; escape "right after the history bar closed"
  quit; area 400 500 300 200; launch 4

  local last gone; last=$(newest); open_selector; photo area
  ui key 124; ui key 124; ui key 126 shift; sleep 0.3; photo area-after-arrows; ui key 36; gone=$(closed)
  note "right, right, ⇧up, Return: closed after $gone ms, picture $(shape "$last"), area $(defaults read com.bettershot.app bs_lastRegionRect) (expected {{402, 510}, {300, 200}})"
  last=$(newest); open_selector; ui key 124 cmd,shift; ui key 125 cmd; sleep 0.3; photo area-after-command-arrows; ui key 36; gone=$(closed)
  note "⌘⇧right, ⌘down, Return: closed after $gone ms, picture $(shape "$last") (expected 310 201)"
  last=$(newest); open_selector; ui key 48; ui type 400; sleep 0.3; photo typed; ui key 36; sleep 0.3; ui key 36; gone=$(closed)
  note "Tab, 400, Return, Return: closed after $gone ms, picture $(shape "$last") (expected 400 201)"
  local up="NO WINDOW SELECTOR"; open_selector; ui key 49; gone=$(closed)
  for try in $(seq 1 15); do pgrep -f 'screencapture -i.* -w' > /dev/null && { up="the window selector of macOS is up"; break; }; sleep 0.2; done
  note "Space: closed after $gone ms, $up"; sleep 0.5; ui key 53; sleep 0.7
  last=$(newest); open_selector; ui drag 900 500 1000 560 opt; photo option; ui key 36; gone=$(closed)
  note "drag of 100 x 60 with ⌥: closed after $gone ms, picture $(shape "$last") (expected 200 120)"

  # macOS 26 keeps ⌘Escape for its Game Overlay. What is left of the keyboard after that?
  quit; defaults delete com.bettershot.app bs_lastRegionRect; launch 4; local try
  open_selector; ui key 53 cmd; note "⌘Escape: closed after $(closed 1500) ms; $(ui front)"; photo command-escape
  ui windows | awk '$2 != 0' > "$OUT/windows-after-command-escape.txt"
  for try in 1 2 3 4 5 6; do [ -z "$(selector)" ] && break; ui key 53; sleep 1.5; done
  if [ -z "$(selector)" ]; then note "    it closed after $((try - 1)) Escapes without ⌘"
  else ui click 1000 500; note "    it stayed open for 6 Escapes without ⌘, and a click closed it after $(closed) ms"; fi
  escape "after Command-Escape"
  alive
}

magnifier() {
  part magnifier
  open_selector; ui move 760 300; photo without; ui hold cmd 1800 & sleep 0.8; photo with-command; wait $!; photo without-again; ui key 53; note "magnifier: Escape closed it after $(closed) ms"
  # A person still holds the shortcut when the selector opens. Its ⌘ must not show the magnifier.
  ui key 21 cmd,shift 2500 & ui wait BetterShot 1900 1000 4000 > /dev/null; sleep 1; photo shortcut-still-held; wait $!
  ui hold cmd 1500 & sleep 0.7; photo command-again; wait $!; ui key 53; note "held shortcut: Escape closed it after $(closed) ms"
}

# Another app is in front, with a window at 300, 200 of 900 x 500 points.
over_another_app() {
  part over-another-app; local last gone
  quit; pad 300 200 900 500; sleep 0.5; area 300 $((H - 200 - 120)) 320 120; launch 4; note "$(ui front)"
  last=$(newest); open_selector; photo selector; ui key 36; gone=$(closed)
  note "closed after $gone ms, picture $(shape "$last" 24) (expected 320 120)"; cp "$(newest)" "$OUT/title-bar.png"   # its buttons must have colors
  ui type "after the capture, "; sleep 0.5; escape "Escape and then type"; sleep 0.3; ui type "after Escape"; sleep 0.7
  note "$(ui front); the other app has: $(cat "$WORK/pad.txt")"

  quit; area 1500 100 200 150; pref bs_snapRegionToWindows -bool true; launch 4; last=$(newest); open_selector
  ui drag 304 204 1196 696; sleep 0.3; photo snapped; ui key 36; closed > /dev/null; note "snapped to the window: picture $(shape "$last") (expected 900 500)"
  quit; pref bs_snapRegionToWindows -bool false; pref bs_captureRegionOnRelease -bool true; area 1500 100 200 150; launch 4; last=$(newest); open_selector
  ui drag 500 400 800 600; closed > /dev/null; note "capture on release: picture $(shape "$last") (expected 300 200)"
  quit; pref bs_captureRegionOnRelease -bool false
  kill "$PAD_PID"; PAD_PID=""
}

pages() {
  python3 - "$WORK" <<'PY'
import random, sys
random.seed(5)
words = "Amber Birch Cedar Delta Ember Fjord Grove Harbor Island Juniper Kelp Lagoon Maple".split()
def table(rows, columns, head):
    cell = lambda r, c: ("Row %d" % r if c == 0 else "Column %d" % c if r == 0 else "%s %d" % (words[(c * 5 + r * 7) % 13], c * 37 % 97 * 10 + r))
    tag = lambda r, c: "th" if (c == 0 if head == "left" else r == 0) else "td"
    body = "".join("<tr>" + "".join("<%s%s>%s</%s>" % (tag(r, c), "" if tag(r, c) == "th" else " style='background:hsl(%d,60%%,%d%%)'" % ((c if head == "left" else r) * 47 % 360, 88 - (r if head == "left" else c) % 3 * 4),
                   cell(r, c), tag(r, c)) for c in range(columns)) + "</tr>" for r in range(rows))
    return ("<style>body{margin:0}table{border-spacing:0;table-layout:fixed;width:%dpx}td,th{width:120px;height:44px;box-sizing:border-box;padding:0 10px;"
            "border:1px solid #ccd;font:15px -apple-system;text-align:left}th{position:sticky;%s:0;background:#1d2433;color:#fff}</style><table>%s</table>") % (columns * 120, head, body)
text = lambda: "<p>" + " ".join(random.choices(words + ["and", "the", "of", "in", "a", "to"], k=random.randint(30, 100))) + ".</p>"
article = ("<style>body{margin:0;font:17px/1.5 -apple-system}header{position:sticky;top:0;height:56px;box-sizing:border-box;padding:16px 24px;background:#fffffff0;border-bottom:1px solid #ccc;font-weight:600}"
           "main{max-width:720px;margin:0 auto}</style><header>Harbor Journal</header><main>" + "".join(text() for _ in range(38)) + "</main>")
# The wide table is lower than the window, so that only the bar at the bottom appears.
for name, page in (("wide-table", table(18, 60, "left")), ("tall-table", table(100, 10, "top")), ("article", article)):
    open("%s/%s.html" % (sys.argv[1], name), "w").write("<!doctype html><meta charset=utf-8><title>%s</title>" % name + page)
PY
}

# show <page>: opens it in Safari, waits until its content is there, and reads where the window is.
show() {
  local try; open -a Safari "$WORK/$1.html"
  for try in $(seq 1 90); do
    sleep 1; [ $try -lt 30 ] && ! ui windows Safari | grep -q "| $1" && continue
    read -r _ _ SX SY SW SH _ <<< "$(ui windows Safari | awk '$2 == 0 && $5 > 600' | head -1)"
    screencapture -x -R "$((SX + 320)),$((SY + 200)),600,500" "$WORK/look.png"
    [ "$(wc -c < "$WORK/look.png")" -gt 12000 ] && { sleep 1; note "$1 is there after $try s: Safari at $SX,$SY with $SW x $SH"; return; }
  done
  note "THE PAGE $1 DID NOT APPEAR"; shot "$1-missing"
}
page_top() {  # the upper edge of the page in Safari's window
  local try top; for try in 1 2 3 4 5; do read -r _ top _ <<< "$(ui ax place Safari AXWebArea)"; [ -n "$top" ] && break; sleep 2; done
  [ -n "$top" ] || note "THE PLACE OF THE PAGE IS UNKNOWN" >&2; echo "${top:-93}"
}
reached() { ui ax tree BetterShot 10 | grep -o 'Scroll Capture, [0-9,]* by [0-9,]* points' | head -1; }

# scroll <name> <left> <top> <width> <height> <dx> <dy>: ⌘⇧S, Return, five scrolls by hand, then Auto Scroll to the end with a pause on the way.
scroll() {
  local name=$1 left=$2 top=$3 width=$4 height=$5 last picture
  quit; area "$left" $((H - top - height)) "$width" "$height"; launch 4
  last=$(newest); ui key 1 cmd,shift; ui wait BetterShot 1900 1000 4000 > /dev/null; sleep 0.7
  ui move $((left + width / 2)) $((top + height / 2)); photo "$name-1-selector"; ui key 36; closed > /dev/null; sleep 1.5; shot "$name-2-start"
  ui scroll "$6" "$7" "" 5; sleep 2; shot "$name-3-by-hand"
  note "$name: area $left,$top with $width x $height; after 300 points by hand: $(reached)"
  ui ax press BetterShot "Start Automatic Scrolling" || note "NO BUTTON FOR AUTO SCROLL"; sleep 1.5
  ui ax press BetterShot "Pause Automatic Scrolling"; sleep 1.5; note "$name: paused at $(reached)"; sleep 1; note "$name: a moment later $(reached)"
  ui ax press BetterShot "Start Automatic Scrolling"
  picture=$(result "$last" 300); shot "$name-4-end"
  [ -n "$picture" ] && cp "$picture" "$OUT/$name-result.png"; note "$name: picture ${picture:+$(size "$picture")}"
  [ -z "$picture" ] && { ui ax tree BetterShot 8 > "$OUT/$name-tree.txt"; ui key 53; }
  alive
}

scrolling() {
  part scrolling; pages; fresh
  pref bs_hotkey_26 -data "$(printf '{"keyCode":1,"modifiers":768,"enabled":true}' | xxd -p | tr -d '\n')"   # ⌘⇧S
  show wide-table; scroll wide-table $((SX + 60)) $((SY + SH - 441)) 900 440 -60 0
  show tall-table; scroll tall-table $((SX + SW - 800)) "$(page_top)" 800 600 0 -60
  show article; scroll article $((SX + SW - 1100)) "$(page_top)" 1100 600 0 -60
}

full_screen() {
  part full-screen; show article; quit; launch 4
  open -a Safari; sleep 1; ui key 3 ctrl,cmd; note "Safari is in full screen after $(ui wait Safari 1900 1000 20000) ms"; sleep 4; shot safari
  escape "over a full screen app"; open_selector; photo selector; ui key 53; closed > /dev/null
  ui move 960 600; ui scroll 0 -60 "" 5; sleep 1; shot safari-scrolled   # without BetterShot, for comparison
  ui scroll 0 60 "" 5; sleep 1; scroll article 400 "$(page_top)" 1100 600 0 -60
  open -a Safari; sleep 1; ui key 3 ctrl,cmd; sleep 3; pkill -x Safari
}

settings() {
  part settings; local row x y; quit; launch 4
  open -a "$APP" "bettershot://settings"; note "settings after $(ui wait BetterShot 500 400 8000) ms"; sleep 2; photo 1-open
  ui click $(ui ax center BetterShot "Capture"); sleep 1.5; photo 2-capture
  row=$(ui ax center BetterShot "Magnifier"); ui move $row; ui scroll 0 -40 "" 5; sleep 1.5
  ui ax tree BetterShot 24 > "$OUT/tree.txt"; row=$(ui ax center BetterShot "Snap to windows" | awk '{ print $2 }')
  read -r x y <<< "$(awk -v row="$row" '$1 == "AXCheckBox" { split($(NF-1), p, ","); split($NF, s, "x"); m = p[2] + s[2] / 2; if (m - row < 30 && row - m < 30) print int(p[1] + s[1] / 2), int(m) }' "$OUT/tree.txt" | head -1)"
  note "Snap to windows is in the row at $row, its switch at $x,$y"; [ -n "$x" ] && ui click "$x" "$y"; sleep 1; photo 3-snap
  note "after the click: bs_snapRegionToWindows = $(defaults read com.bettershot.app bs_snapRegionToWindows 2>&1 | tail -1)"
  alive
}

recording_area() {
  part recording-area; quit; pad 300 200 900 500; area 500 480 300 200; launch 4
  # The recording area uses the same selector.
  for key in 53 36; do
    ui key 23 cmd,shift; sleep 1.5; ui ax press BetterShot "Area - drag to select the region to record"; note "recording area opened after $(ui wait BetterShot 1900 1000 4000) ms"
    sleep 0.7; photo recording-area-$key; ui key $key; note "recording area: key $key closed it after $(closed) ms"; sleep 1; photo recording-area-$key-after; ui key 53; sleep 0.7
  done
  alive; kill "$PAD_PID"; PAD_PID=""
}

keyboard; magnifier; over_another_app; scrolling; full_screen; settings; recording_area
quit
grep -h "proof\]" "$ROOT"/keyboard/app.log | head -60
