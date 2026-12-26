#!/bin/bash
# faults.sh <stock 0.5.9 app>: the same steps in 0.5.9 and in the merged app, for faults of 0.5.9 that this version repairs.
. proof/lib.sh
NEW="$APP"; [ -x "$1/Contents/MacOS/BetterShot" ] && [ -x "$NEW/Contents/MacOS/BetterShot" ] || { echo "an app is missing"; exit 1; }
defaults write com.apple.dock autohide -bool true; killall Dock; sleep 6      # a card stands above a Dock that is still there
defaults write com.apple.universalaccess reduceMotion -bool true 2>/dev/null
part() { limit 40 screencapture -x -C -R "$2,$3,$4,$5" "$OUT/$1.png"; }                # name x y width height, with the pointer
buttons() { ui ax tree BetterShot 14 | grep -c 'AXButton.*"Copy"'; }          # cards that show their buttons
typed() { wc -c < "$WORK/pad.txt" | tr -d ' '; }
newest() { ls -t "$SAVES"/*.png 2>/dev/null | head -1; }
hotkey() { pref "bs_hotkey_$1" -data "$(printf '{"keyCode":%d,"modifiers":%d,"enabled":true}' "$2" "$3" | xxd -p | tr -d '\n')"; }
row() { printf '%-60s %-8s %s\n' "$2" "$1" "$3" | tee -a "$OUT/faults.txt"; }

page() {                                                                      # tall-table: its first row stays at the top. article: so does its header, and the page shines through it.
  python3 - "$WORK" <<'PY'
import random, sys
words = "Amber Birch Cedar Delta Ember Fjord Grove Harbor Island Juniper Kelp Lagoon Maple".split()
rows = "".join("<tr>" + "".join("<th>Column %d</th>" % c if r == 0 else "<td style='background:hsl(%d,60%%,%d%%)'>%s</td>" % (r * 47 % 360, 88 - c % 3 * 4,
               "Row %d" % r if c == 0 else "%s %d" % (words[(c * 5 + r * 7) % 13], c * 370 % 970 + r)) for c in range(6)) + "</tr>" for r in range(61))
open(sys.argv[1] + "/tall-table.html", "w").write("<!doctype html><meta charset=utf-8><title>tall-table</title><style>body{margin:0}table{border-spacing:0;table-layout:fixed;width:900px}"
    "td,th{height:44px;box-sizing:border-box;padding:0 10px;border:1px solid #ccd;font:15px -apple-system;text-align:left}"
    "th{position:sticky;top:0;background:#1d2433;color:#fff}</style><table>%s</table>" % rows)
random.seed(5)
text = "".join("<p>" + " ".join(random.choices(words + ["and", "the", "of", "in", "a", "to"], k=70)) + ".</p>" for _ in range(24))
open(sys.argv[1] + "/article.html", "w").write("<!doctype html><meta charset=utf-8><title>article</title><style>body{margin:0;font:17px/1.5 -apple-system}main{width:760px;margin:0 40px}"
    "header{position:sticky;top:0;height:56px;box-sizing:border-box;padding:14px 24px;background:#ffffffb3;-webkit-backdrop-filter:blur(12px);border-bottom:4px solid #d81b60;font-weight:600}"
    "</style><header>Harbor Journal</header><main>%s</main>" % text)
PY
  local try; open -a Safari "$WORK/$1.html"
  for try in $(seq 1 90); do
    sleep 1; [ $try -lt 30 ] && ! ui windows Safari | grep -q "| $1" && continue
    read -r _ _ SX SY SW SH _ <<< "$(ui windows Safari | awk '$2 == 0 && $5 > 600' | head -1)"
    screencapture -x -R "$((SX + 320)),$((SY + 200)),600,500" "$WORK/look.png"
    [ "$(wc -c < "$WORK/look.png")" -gt 12000 ] && { sleep 1; note "the page is there after $try s: Safari at $SX,$SY with $SW x $SH"; return; }
  done
  note "THE PAGE DID NOT APPEAR"; shot page-missing
}
top_of_page() { local try top; for try in 1 2 3 4 5; do read -r _ top _ <<< "$(ui ax place Safari AXWebArea)"; [ -n "$top" ] && break; sleep 2; done; echo "${top:-93}"; }

scrolled() {                                                                  # name, page: Auto Scroll to its end. `HIGH` is the height of the picture.
  local which=$1 top high last picture="" try; page "$2"; top=$(top_of_page); high=$((SY + SH - top)); pref bs_lastRegionRect -string "{{$((SX + 30)), $((1080 - top - high))}, {840, $high}}"; launch 4; last=$(newest)
  ui key 1 cmd,shift; ui wait BetterShot 1900 1000 4000 > /dev/null; sleep 0.7; ui move $((SX + 450)) $((top + 300)); ui key 36; sleep 2.5
  ui ax press BetterShot "Start Automatic Scrolling" || note "NO BUTTON FOR AUTO SCROLL"; picture=""
  for try in $(seq 1 240); do sleep 0.25; [ -n "$(newest)" ] && [ "$(newest)" != "$last" ] && { sleep 1; picture=$(newest); break; }; done
  shot "$which-$2-end"
  if [ -z "$picture" ]; then ui ax press BetterShot "Done" || ui key 36; sleep 3; [ "$(newest)" != "$last" ] && picture=$(newest); fi
  [ -n "$picture" ] && cp "$picture" "$OUT/$which-$2.png"
  HIGH=$([ -n "$picture" ] && sips -g pixelHeight "$picture" | awk '/pixelHeight/ { print $2 }'); ui key 53; alive; quit
}
headers() {                                                                   # how often the red line of the header is in a picture
  sips -s format bmp "$1" --out "$WORK/count.bmp" > /dev/null; python3 - "$WORK/count.bmp" <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read(); at, w, h, bits = struct.unpack_from("<I", d, 10)[0], *struct.unpack_from("<ii", d, 18), struct.unpack_from("<H", d, 28)[0]
n = 0; before = False
for y in range(abs(h)):
    b, g, r = d[at + y * ((w * bits + 31) // 32 * 4) + 10 * bits // 8:][:3]
    now = r > 170 and g < 100 and 50 < b < 150; n += now and not before; before = now
print(n)
PY
}

recording() {                                                                 # waits until it runs, and not while it is preparing
  local try; for try in $(seq 1 300); do ui ax tree BetterShot | grep -q 'Stop and save recording, [0-9:]*[1-9] ' && return; sleep 0.2; done; note "NOT RECORDING"
}

from_the_bar() {                                                              # name: a screenshot from the capture bar, over another app that has the keyboard
  local which=$1 letters last button="" try
  launch 4; pad 600 380 720 400; sleep 1; ui key 19 cmd,shift
  for try in $(seq 1 20); do button=$(ui ax tree BetterShot | grep -oE '"Screen( \([^"]*)?"' | head -1 | tr -d '"'); [ -n "$button" ] && break; sleep 0.25; done
  shot "$which-bar"; ui windows BetterShot > "$OUT/$which-bar.txt"; note "$which: the button is '$button' after $try looks"
  last=$(newest); ui ax press BetterShot "$button" || note "$which: NO BUTTON FOR A SCREENSHOT OF THE SCREEN"
  for try in $(seq 1 40); do [ "$(newest)" != "$last" ] && break; sleep 0.25; done; sleep 1
  if [ "$(newest)" != "$last" ]; then cp "$(newest)" "$OUT/$which-from-the-bar.png"; else note "$which: NO PICTURE FROM THE BAR"; fi
  letters=$(typed); ui type hello; sleep 1; shot "$which-after-the-bar"
  row "$which" "A screenshot from the capture bar, then \"hello\" typed in the app" "$(($(typed) - letters)) of 5 letters arrive"; kill "$PAD_PID"; PAD_PID=""; quit
}

steps() {                                                                     # name, app
  local which=$1 letters windows last picture try; APP="$2"
  fresh; pref bs_overlayDismissDelay -float 16
  hotkey 26 1 768; hotkey 40 0 6144; hotkey 41 15 6144                       # ⌘⇧S scrolling capture, ⌃⌥A record an area, ⌃⌥R stop
  hotkey 43 2 6144                                                            # ⌃⌥D start over
  launch 5; ui move 500 500; ui key 20 cmd,shift; ui wait BetterShot 100 100 > /dev/null; sleep 2.5; part "$which-new-card" 1440 680 480 400
  row "$which" "A new card while the pointer is elsewhere" "$([ "$(buttons)" = 0 ] && echo "shows the picture" || echo "shows its buttons over the picture")"

  pad 600 380 720 400; ui key 20 cmd,shift; sleep 4; ui move 1810 995; sleep 1; part "$which-before-copy" 1440 540 480 540
  ui click $(ui ax center BetterShot "Copy"); sleep 2; letters=$(typed); ui type hello; sleep 1; part "$which-after-copy" 560 340 1360 740
  row "$which" "Copy on a card, then \"hello\" typed in the app in front" "$(($(typed) - letters)) of 5 letters arrive"
  kill "$PAD_PID"; PAD_PID=""; quit; launch 4

  ui key 21 cmd,shift; ui wait BetterShot 1900 1000 4000 > /dev/null; sleep 0.7; ui key 53 cmd,shift; try=$(ui gone BetterShot 1900 1000 2500)
  case "$try" in not*) try="stays open";; *) try="closes it";; esac; row "$which" "Escape in the area selector while ⌘⇧ are still down" "$try"
  for try in 1 2 3 4; do ui windows BetterShot | awk '$5 >= 1900 && $6 >= 1000 { f = 1 } END { exit !f }' || break; ui key 53; sleep 1; done

  open -a "$APP" "bettershot://settings"; ui wait BetterShot 400 300 30000 > /dev/null; sleep 6; ui windows BetterShot > "$OUT/$which-link.txt"; shot "$which-link"
  windows=$(awk '$2 == 0 && $5 >= 400 && $6 >= 300' "$OUT/$which-link.txt" | sed 's/.*| //' | sort | paste -sd, - | sed 's/,/, /g')
  row "$which" "The link bettershot://settings" "opens: ${windows:-nothing}"
  quit

  # Another app is in front, and it has the keyboard.
  launch 4; pad 600 380 720 400; sleep 1; ui key 124; letters=$(typed); open -a "$APP" "bettershot://capture/fullscreen"; sleep 7; ui type hello; sleep 1; shot "$which-after-link"
  row "$which" "A link takes a screenshot, then \"hello\" typed in the app" "$(($(typed) - letters)) of 5 letters arrive"; kill "$PAD_PID"; PAD_PID=""; quit
  launch 4; pad 600 380 720 400; sleep 1; ui key 23 cmd,shift; ui wait BetterShot 500 100 > /dev/null; sleep 0.8; ui ax press BetterShot "Display - record the whole screen" || note "$which: NO BUTTON FOR THE SCREEN"; recording; sleep 1; ui key 124; letters=$(typed); ui type abc; sleep 1; [ $(($(typed) - letters)) = 3 ] || note "$which: LETTERS DID NOT ARRIVE BEFORE THE QUESTION"
  ui key 2 ctrl,opt; sleep 2; shot "$which-question"; ui key 53; sleep 1.5; letters=$(typed); ui type hello; sleep 1; shot "$which-after-question"
  row "$which" "Cancel after Start Over, then \"hello\" typed in the app" "$(($(typed) - letters)) of 5 letters arrive"; ui key 15 ctrl,opt; sleep 10; kill "$PAD_PID"; PAD_PID=""; quit

  from_the_bar "$which"

  # Nothing moves on this part of the screen. An earlier step made a recording too, so only a new one counts.
  films() { find "$LIBRARY/Recordings" -name screen.mov 2>/dev/null | sort; }; films > "$WORK/films.txt"
  launch 4; ui key 0 ctrl,opt; ui wait BetterShot 1900 1000 6000 > /dev/null; sleep 0.8; ui drag 500 300 1000 640; sleep 0.5; ui key 36; recording
  sleep 6; shot "$which-still-screen-runs"; try=$(ui ax tree BetterShot | grep -oE 'Stop and save recording, [0-9:]+' | head -1 | grep -oE '[0-9:]+$'); ui key 15 ctrl,opt; sleep 8; shot "$which-still-screen"
  last=$(films | comm -13 "$WORK/films.txt" - | head -1); picture=""
  [ -n "$last" ] && picture=$(avmediainfo "$last" | awk '/^Duration/ { print $2; exit }'); note "$which: new film '$last', '$picture' s"
  row "$which" "A recording of a part of the screen where nothing moves" "$([ -n "$picture" ] && echo "a film of $picture s" || echo "no film") when the bar said ${try:-nothing}"; quit

  scrolled "$which" tall-table; row "$which" "Scrolling capture of a table of 61 rows, 2,684 points high" "$([ -n "$HIGH" ] && echo "$HIGH points high" || echo "no picture")"
  scrolled "$which" article; row "$which" "Scrolling capture under a header that the page shines through" "$([ -n "$HIGH" ] && echo "shows the header $(headers "$OUT/$which-article.png") time(s)" || echo "no picture")"
  pkill -x Safari; sleep 1
}
steps "0.5.9" "$1"
steps "0.5.90" "$NEW"
sort -s -k1,58 "$OUT/faults.txt" > "$OUT/table.txt"; cat "$OUT/table.txt"
