#!/bin/bash
# The region selector and scrolling capture in both directions in the real app, with real keys and a real pointer.
# ProofLog.swift writes the app's own view into app.log.
source proof/lib.sh
# A Retina display takes so long to draw the dimmed screen that a drag can still run after the 2 s of the kit.
ui() { "$WORK/ui" "$@"; local code=$?; [ "${STAGE:-}" = retina ] && [ "$1" = drag ] && sleep 7; return $code; }
ROOT="$OUT"; H=1080; failed=0; S=$(ui size | awk '{ print $4 }')      # pixels in a point
fail() { note "FAILED: $*"; echo "::error::$*"; failed=1; }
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
points() { size "$1" | awk -v s="$S" '{ print $1 / s, $2 / s }'; }
shape() { local picture; picture=$(result "$@"); [ -n "$picture" ] && points "$picture" || echo "NO PICTURE"; }   # in points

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
  note "Tab, 400, Return, Return: closed after $gone ms, picture $(shape "$last") (expected 400 pixels, $(awk -v s="$S" 'BEGIN { print 400 / s }') 201)"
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

# What the pull request shows: draw an area, move it with the arrow keys, set an edge with the magnifier, type a width, take it.
demo() {
  part film; fresh; wallpaper; pad 360 220 980 560; launch 4
  ui type "Harbor walk, Saturday: meet at the pier at nine, bring the map and the blue jacket."; ui move 900 900
  film selector 26
  ui key 21 cmd,shift; ui wait BetterShot 1900 1000 4000 > /dev/null; sleep 0.8
  ui drag 420 300 1000 620 "" 500; sleep 0.8
  for _ in 1 2 3 4 5 6; do ui key 124; sleep 0.12; done; for _ in 1 2 3; do ui key 125 shift; sleep 0.2; done; sleep 0.6
  ui move 1300 640; ui hold cmd 5200 & sleep 0.6; ui move 1338 700; sleep 0.5; ui move 1342 778; sleep 1.6; photo magnifier; wait $!
  ui key 48; sleep 0.4; ui type 1200; sleep 0.8; photo typed; ui key 36; sleep 1.2; ui key 36; closed > /dev/null; sleep 2; photo card
  cut; quit; kill "$PAD_PID"; PAD_PID=""
}

magnifier() {
  part magnifier
  open_selector; ui move 760 300; photo without; ui hold cmd 1800 & sleep 0.8; photo with-command; wait $!; photo without-again; ui key 53; note "magnifier: Escape closed it after $(closed) ms"
  # A person still holds the shortcut when the selector opens. Its ⌘ must not show the magnifier.
  ui key 21 cmd,shift 2500 & ui wait BetterShot 1900 1000 4000 > /dev/null; sleep 1; photo shortcut-still-held; wait $!
  ui hold cmd 1500 & sleep 0.7; photo command-again; wait $!; ui key 53; note "held shortcut: Escape closed it after $(closed) ms"
}

crosshair_lines() {
  part crosshair-lines; local lines last picture
  quit; pad 300 200 900 500; defaults delete com.bettershot.app bs_lastRegionRect; launch 4
  open_selector; ui move 1000 500; sleep 0.3; photo faint; ui key 53; closed > /dev/null
  quit; pref bs_regionCrosshairLines -string command; launch 4
  open_selector; ui move 1000 500; sleep 0.3; photo command-up; ui hold cmd 1800 & sleep 0.8; photo command-held; wait $!; ui key 53; closed > /dev/null
  quit; pref bs_regionCrosshairLines -string always; launch 4
  open_selector; ui move 1000 500; sleep 0.3; photo clear; ui key 124 shift; ui key 125 shift; sleep 0.3; photo clear-after-arrows
  ui drag 700 400 1400 800 "" 2500 & sleep 1.9; photo clear-in-a-drag; wait $!; sleep 0.3; photo clear-and-an-area
  ui drag 1400 800 1300 750 "" 2500 & sleep 1.9; photo clear-in-a-resize; wait $!; ui key 53; note "Escape closed it after $(closed) ms"

  # The same area with faint and with clear lines: the picture must not know the difference.
  pref bs_captureRegionOnRelease -bool true
  for lines in off always; do
    quit; defaults delete com.bettershot.app bs_lastRegionRect 2>/dev/null; pref bs_regionCrosshairLines -string $lines; launch 4; last=$(newest); open_selector
    ui drag 900 560 1300 760; closed > /dev/null; picture=$(result "$last")
    [ -n "$picture" ] || { fail "no picture with the lines $lines"; continue; }
    cp "$picture" "$OUT/captured-$lines.png"; sips -s format bmp "$picture" --out "$WORK/$lines.bmp" > /dev/null; note "lines $lines: picture $(points "$picture") (expected 400 200)"
  done
  if cmp "$WORK/off.bmp" "$WORK/always.bmp"; then note "the pictures with faint and with clear lines are the same"; else fail "the pictures with faint and with clear lines differ"; fi
  quit; defaults delete com.bettershot.app bs_captureRegionOnRelease; defaults delete com.bettershot.app bs_regionCrosshairLines; kill "$PAD_PID"; PAD_PID=""
}

# Another app is in front, with a window at 300, 200 of 900 x 500 points.
over_another_app() {
  part over-another-app; local last gone
  quit; pad 300 200 900 500; sleep 0.5; area 300 $((H - 200 - 120)) 320 120; launch 4; note "$(ui front)"
  last=$(newest); open_selector; photo selector; ui key 36; gone=$(closed)
  note "closed after $gone ms, picture $(shape "$last" 24) (expected 320 120)"; cp "$(newest)" "$OUT/title-bar.png"   # its buttons must have colors
  ui type "after the capture, "; sleep 0.5; escape "Escape and then type"; sleep 0.3; ui type "after Escape"; sleep 0.7
  note "$(ui front); the other app has: $(cat "$WORK/pad.txt")"

  # The capture bar has the keyboard while it is open. The picture shows the other app as it was before, and that app gets the letters again.
  last=$(newest); ui key 19 cmd,shift; ui wait BetterShot 500 80 > /dev/null; sleep 1; photo capture-bar
  ui ax press BetterShot "$(ui ax tree BetterShot | grep -oE '"Area( \([^"]*)?"' | head -1 | tr -d '"')" || fail "no button for an area in the bar"
  ui wait BetterShot 1900 1000 4000 > /dev/null; sleep 0.7; ui key 36; closed > /dev/null
  note "from the bar: picture $(shape "$last" 24) (expected 320 120)"; cp "$(newest)" "$OUT/title-bar-from-the-bar.png"
  ui type ", and from the bar"; sleep 0.7
  if [[ "$(cat "$WORK/pad.txt")" = *", and from the bar" ]]; then note "the other app has the letters after a picture from the bar"; else fail "the letters after a picture from the bar are lost: $(cat "$WORK/pad.txt"), $(ui front)"; fi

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
article = ("<style>body{margin:0;font:17px/1.5 -apple-system}header{position:sticky;top:0;height:56px;box-sizing:border-box;padding:16px 24px;background:#ffffffb3;-webkit-backdrop-filter:blur(12px);border-bottom:1px solid #ccc;font-weight:600}"
           "main{max-width:720px;margin:0 auto}</style><header>Harbor Journal</header><main>" + "".join(text() for _ in range(38)) + "</main>")
banner = article + ("<div style='position:fixed;left:0;right:0;bottom:0;height:580px;box-sizing:border-box;padding:24px;background:#1d2433;color:#fff'><b>We value your privacy</b>"
                    + "".join("<p>" + " ".join(random.choices(words, k=60)) + ".</p>" for _ in range(3)) + "<button>Accept</button></div>")
# A bar floats over this one after the first step, and twice more of the page comes 0.4 s after its gray boxes are in view.
# The third time nothing comes, the last box goes away, and the page is shorter.
more = ["".join(text() for _ in range(6)), "".join(text() for _ in range(4)) + "<p><b>This is the end.</b></p>"]
feed = ("<style>body{margin:0;font:17px/1.5 -apple-system}main,#boxes{max-width:720px;margin:0 auto}nav{position:fixed;top:12px;left:50%%;width:480px;margin-left:-240px;box-sizing:border-box;"
        "padding:14px 22px;border-radius:26px;background:#ffffffcc;-webkit-backdrop-filter:blur(10px);box-shadow:0 1px 6px #0003;font-weight:600;opacity:0}"
        "#boxes div{height:110px;margin:0 0 20px;background:#e4e6ea;border-radius:10px}</style><nav>Harbor Journal</nav><main id=page>%s</main><div id=boxes><div></div><div></div><div></div></div>"
        "<script>const parts=%s;let waits=false;const bar=document.querySelector('nav'),page=document.getElementById('page'),boxes=document.getElementById('boxes');"
        "function look(){bar.style.opacity=scrollY>10?1:0;if(waits||!boxes.isConnected||innerHeight+scrollY<boxes.offsetTop)return;waits=true;"
        "setTimeout(()=>{if(!parts.length)boxes.remove();else page.insertAdjacentHTML('beforeend',parts.shift());if(!parts.length)while(boxes.children.length>1)boxes.lastChild.remove();"
        "waits=false;look()},400)}addEventListener('scroll',look)</script>") % ("".join(text() for _ in range(12)), __import__("json").dumps(more))
# A film that is higher than the window hides every step.
storm = ("<style>body{margin:0;font:17px/1.5 -apple-system}main{max-width:720px;margin:0 auto}canvas{display:block;width:100%%;height:3000px;image-rendering:pixelated}</style><main>%s</main><canvas width=110 height=300></canvas><main>%s</main>"
         "<script>const c=document.querySelector('canvas').getContext('2d'),d=c.createImageData(110,300);setInterval(()=>{for(let i=0;i<d.data.length;i++)d.data[i]=i%%4==3?255:Math.random()*256;c.putImageData(d,0,0)},60)</script>") % ("".join(text() for _ in range(9)), "".join(text() for _ in range(9)))
# The wide table is lower than the window, so that only the bar at the bottom appears.
for name, page in (("wide-table", table(18, 60, "left")), ("tall-table", table(100, 10, "top")), ("article", article), ("banner", banner), ("feed", feed), ("storm", storm)):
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
  [ -z "$picture" ] && { fail "$name: Auto Scroll did not end"; ui ax tree BetterShot 8 > "$OUT/$name-tree.txt"; ui key 53; }
  alive
}

# A banner that stays hides so much of the page that a normal step of Auto Scroll is too far.
says() {
  if ui ax tree BetterShot 10 | grep -q "Moved too far"; then note "$1: “Moved too far. Scroll back a little.”"; else fail "$1: the message is missing"; fi; shot "$2"
}
banner() {
  local left=$((SX + SW - 1100)) top last picture; top=$(page_top); quit; area "$left" $((H - top - 600)) 1100 600; launch 4
  last=$(newest); ui key 1 cmd,shift; ui wait BetterShot 1900 1000 4000 > /dev/null; sleep 0.7
  ui move $((left + 550)) $((top + 150)); ui key 36; closed > /dev/null; sleep 1.5; shot banner-1-start
  ui scroll 0 -300 "" 1; sleep 1.5; says "banner: 300 points at once by hand" banner-2-too-far
  ui ax press BetterShot "Start Automatic Scrolling"; sleep 2; says "banner: Auto Scroll waits" banner-3-auto-scroll-waits
  ui scroll 0 200 "" 1; sleep 1.5; note "banner: 200 points back: $(reached)"; shot banner-4-back
  ui ax press BetterShot "Start Automatic Scrolling" || fail "Auto Scroll cannot start again"
  picture=$(result "$last" 400); shot banner-5-end; [ -n "$picture" ] && cp "$picture" "$OUT/banner-result.png"; note "banner: picture ${picture:+$(size "$picture")}"
  [ -n "$picture" ] || { fail "banner: no picture"; ui key 53; }
  alive
}

# Auto Scroll cannot find its way through the film. It says so, and that stays there until a hand goes on.
storm() {
  local left=$((SX + SW - 1100)) top try; top=$(page_top); quit; area "$left" $((H - top - 600)) 1100 600; launch 4
  ui key 1 cmd,shift; ui wait BetterShot 1900 1000 4000 > /dev/null; sleep 0.7; ui key 36; closed > /dev/null; sleep 1.5
  ui ax press BetterShot "Start Automatic Scrolling"
  for try in $(seq 1 160); do lost && break; sleep 0.25; done; note "storm: the message came after $try looks"
  sleep 3; if lost; then note "storm: the message is still there after 3 s"; else fail "storm: the message has gone"; fi; shot storm-lost
  ui key 53; sleep 0.5; alive
}
lost() { ui ax tree BetterShot 10 | grep -q "Auto Scroll lost its place"; }

scrolling() {
  part scrolling; pages; fresh
  pref bs_hotkey_26 -data "$(printf '{"keyCode":1,"modifiers":768,"enabled":true}' | xxd -p | tr -d '\n')"   # ⌘⇧S
  show wide-table; scroll wide-table $((SX + 60)) $((SY + SH - 441)) 900 440 -60 0
  show tall-table; scroll tall-table $((SX + SW - 800)) "$(page_top)" 800 600 0 -60
  show article; scroll article $((SX + SW - 1100)) "$(page_top)" 1100 600 0 -60
  show feed; scroll feed $((SX + SW - 1100)) "$(page_top)" 1100 600 0 -60
  show storm; storm
  show banner; banner
}

full_screen() {
  part full-screen; sed 's/<title>article/<title>journal/' "$WORK/article.html" > "$WORK/journal.html"; show journal; quit; launch 4
  open -a Safari; sleep 1; ui key 3 ctrl,cmd; sleep 12; shot safari; note "the page starts at $(page_top)"
  escape "over a full screen app"; open_selector; photo selector; ui key 53; closed > /dev/null
  ui move 960 600; ui scroll 0 -60 "" 5; sleep 1; shot safari-scrolled   # without BetterShot, for comparison
  ui scroll 0 60 "" 5; sleep 1; scroll journal 400 "$(page_top)" 1100 600 0 -60
  [ -f "$OUT/journal-result.png" ] || fail "no picture of the page in full screen"
  open -a Safari; sleep 1; ui key 3 ctrl,cmd; sleep 3; pkill -x Safari
}

# control <roles> <row>: the middle of the control in the row with that name
control() {
  local row; row=$(ui ax center BetterShot "$2") || return
  ui ax tree BetterShot 24 | awk -v roles="^($1)\$" -v row="${row#* }" '$1 ~ roles { split($(NF-1), p, ","); split($NF, s, "x"); m = p[2] + s[2] / 2; if (m - row < 30 && row - m < 30) { print int(p[1] + s[1] / 2), int(m); exit } }'
}
stored() { defaults read com.bettershot.app "$1" 2>/dev/null || echo nothing; }
stores() { local value; value=$(stored "$1"); if [ "$value" = "$2" ]; then note "$1 = $value"; else fail "$1 = $value, expected $2"; fi; }

settings() {
  part settings; local x y; quit; defaults delete com.bettershot.app bs_snapRegionToWindows 2>/dev/null; launch 4
  open -a "$APP" "bettershot://settings"; note "settings after $(ui wait BetterShot 500 400 8000) ms"; sleep 2; photo 1-open
  # On the Home page, a heading has the same name as the entry in the sidebar.
  read -r x y <<< "$(ui ax tree BetterShot 24 | awk '$1 == "AXStaticText" && /\["Capture"\]/ { split($(NF-1), p, ","); split($NF, s, "x"); print int(p[1] + s[1] / 2), int(p[2] + s[2] / 2); exit }')"
  [ -n "$x" ] || { fail "Capture is not in the sidebar"; return; }
  ui click "$x" "$y"; sleep 1.5; photo 2-capture; ui ax tree BetterShot 24 > "$OUT/tree.txt"
  ui move $(ui ax center BetterShot "Magnifier") || { fail "the row Magnifier is missing"; return; }
  ui scroll 0 -40 "" 5; sleep 1.5; photo 3-scrolled

  read -r x y <<< "$(control "AXCheckBox|AXSwitch" "Snap to windows")"; [ -n "$x" ] || { fail "the switch of Snap to windows is missing"; return; }
  ui click "$x" "$y"; sleep 1; photo 4-snap; stores bs_snapRegionToWindows 1

  read -r x y <<< "$(control "AXPopUpButton|AXMenuButton" "Crosshair lines")"; [ -n "$x" ] || { fail "the menu of Crosshair lines is missing"; return; }
  ui click "$x" "$y"; sleep 0.8; photo 5-lines-menu; ui key 125; ui key 125; sleep 0.3; ui key 36; sleep 1; photo 6-lines; stores bs_regionCrosshairLines always

  read -r x y <<< "$(control "AXPopUpButton|AXMenuButton" "Magnifier")"; [ -n "$x" ] || { fail "the menu of the magnifier is missing"; return; }
  ui click "$x" "$y"; sleep 0.8; photo 7-magnifier-menu; ui key 126; sleep 0.3; ui key 36; sleep 1; photo 8-magnifier; stores bs_regionMagnifier off

  ui ax press BetterShot "Restore Defaults…" || fail "no button Restore Defaults…"; sleep 1.5; photo 9-question
  ui ax press BetterShot "Restore Defaults"; sleep 1.5; photo 10-restored
  for key in bs_snapRegionToWindows bs_regionCrosshairLines bs_regionMagnifier; do stores $key nothing; done
  alive
}

recording_area() {
  part recording-area; quit; pad 300 200 900 500; area 500 480 300 200; launch 4
  # The recording area uses the same selector. Return starts the recording, and then all but the area stays dark.
  for key in 53 36; do
    ui key 23 cmd,shift; sleep 1.5; ui ax press BetterShot "Area - drag to select the region to record"; note "recording area opened after $(ui wait BetterShot 1900 1000 4000) ms"
    sleep 0.7; photo recording-area-$key; ui key $key
    if [ $key = 53 ]; then note "recording area: Escape closed it after $(closed) ms"; else sleep 2.5; ui ax tree BetterShot 24 | grep -q "Stop and save recording" && note "recording area: Return started the recording" || fail "recording area: Return started no recording"; fi
    sleep 1; photo recording-area-$key-after; ui key 53; sleep 0.7
  done
  alive; kill "$PAD_PID"; PAD_PID=""
}

demo; keyboard; magnifier; crosshair_lines; over_another_app; scrolling; full_screen; settings; recording_area
quit
grep -h "proof\]" "$ROOT"/keyboard/app.log | head -60
exit $failed
