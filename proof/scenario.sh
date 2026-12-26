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


# How often the app before is in front again after a picture from the capture bar. LOAN=1 turns the possible repair on.
letters() { cat "$WORK/pad.txt" | wc -c | tr -d ' '; }
got() { local before=$1 try; for try in $(seq 1 15); do [ "$(letters)" -gt "$before" ] && return 0; sleep 0.1; done; return 1; }
back() { case "$(ui front)" in front=Pad*) ;; *) ui click 340 210; sleep 0.5;; esac; }      # the title bar of the pad
mark() { echo "=== $*" >> "$OUT/app.log"; }
from_bar() {                                                       # button, seconds until it is pressed
  local button before; ui key 19 cmd,shift; ui wait BetterShot 500 80 3000 > /dev/null; sleep "$2"
  button=$(ui ax tree BetterShot | grep -oE "\"$1( \\([^\"]*)?\"" | head -1 | tr -d '"')
  ui ax press BetterShot "$button" > /dev/null || { note "no button $1"; ui key 53; return 1; }
  if [ "$1" = Area ]; then ui wait BetterShot 1900 1000 4000 > /dev/null; sleep "$3"; ui key 36; closed > /dev/null; else sleep 1.2; fi
}
by_key() { open_selector; ui key 36; closed > /dev/null; }
rounds() {                                                         # what, how often, command
  local what="$1" n=$2 i before lost=0; shift 2
  for i in $(seq 1 "$n"); do
    back; mark "$what $i"; "$@"; before=$(letters); ui type x
    got "$before" || { lost=$((lost + 1)); mark "LOST $what $i"; note "lost: $what $i, $(ui front)"; ui key 53; sleep 0.3; }
    sleep 0.3
  done
  note "$(printf '%-44s %2d of %2d rounds lost the letter' "$what" $lost "$n")"
}
part probe; fresh; pref bs_overlayDismissDelay -float 2; area 300 $((H - 200 - 120)) 320 120; pad 300 200 900 500; sleep 0.5
launch 4
rounds "by its key" 4 by_key
rounds "Area in the bar, slow" 8 from_bar Area 1 0.7
rounds "Area in the bar, quick" 8 from_bar Area 0 0.1
rounds "Screen in the bar" 5 from_bar Screen 0.3

# The capture bar is open while the person goes to another Space. The picture must show that Space. OLD=1 is the code before.
part spaces
here() { ui windows Pad | grep -c "| Pad"; }                       # 1 in the first Space, 0 in the second
go() { ui key "$1" ctrl,fn; sleep 2; }
open -a "Mission Control"; sleep 3; shot 0-mission-control; ui ax tree Dock 60 > "$OUT/dock.txt"
ui ax press Dock "add desktop" || note "NO BUTTON FOR A NEW SPACE"
sleep 2; shot 0-mission-control-2; ui key 53; sleep 2; note "first Space: Pad windows $(here), $(ui front)"
go 124; note "second Space: Pad windows $(here), $(ui front)"; shot 0-second-space
[ "$(here)" = 0 ] || { ui key 124 ctrl; sleep 2; note "again: Pad windows $(here)"; }
go 123; note "back: Pad windows $(here), $(ui front)"
space_round() {                                                    # name, button, which app is in the second Space
  local last picture button; back; ui key 19 cmd,shift; ui wait BetterShot 500 80 3000 > /dev/null; sleep 0.7
  go 124; note "$1: in the second Space with the bar, Pad windows $(here), $(ui front)"; shot "$1-bar"; last=$(newest)
  button=$(ui ax tree BetterShot | grep -oE "\"$2( \\([^\"]*)?\"" | head -1 | tr -d '"'); ui ax press BetterShot "$button" > /dev/null || note "no button $2"
  if [ "$2" = Area ]; then ui wait BetterShot 1900 1000 4000 > /dev/null; sleep 0.7; ui key 36; closed > /dev/null; fi
  picture=$(result "$last" 40); [ -n "$picture" ] && cp "$picture" "$OUT/$1-picture.png"
  note "$1: after the picture: Pad windows $(here), $(ui front), picture ${picture:+$(size "$picture")}"; ui type "s"; shot "$1-after"
  ui key 53; sleep 0.3; go 123; [ "$(here)" = 1 ] || { go 123; note "still away: $(here)"; }
}
for old in 1 0; do quit; export OLD=$old; launch 4; space_round "empty-old$old-screen" Screen; space_round "empty-old$old-area" Area; done
# Another app in the second Space.
go 124; cp "$WORK/Pad" "$WORK/Other"; "$WORK/Other" "$WORK/other.txt" 700 150 800 600 >> "$OUT/pad.log" 2>&1 & OTHER=$!
ui wait Other 100 100 > /dev/null; sleep 1; note "second Space: Other windows $(ui windows Other | wc -l | tr -d ' '), Pad windows $(here), $(ui front)"; go 123
for old in 1 0; do quit; export OLD=$old; launch 4; space_round "other-old$old-screen" Screen; space_round "other-old$old-area" Area; note "Other has: $(cat "$WORK/other.txt")"; done
kill $OTHER

# Two links right after each other. The window of the first one must stay in front.
part links
cp Resources/Onboarding/coast.png "$WORK/coast.png"
for old in 1 0 1 0; do
  quit; export OLD=$old; launch 4; back; note "OLD=$old, before: $(ui front)"
  open "bettershot://annotate?filepath=$WORK/coast.png"; ui wait BetterShot 700 500 15000 > /dev/null; sleep 0.3; note "the editor is open: $(ui front)"
  open "bettershot://pin?filepath=$WORK/coast.png"; sleep 1.5; note "OLD=$old, after the second link: $(ui front)"; shot "links-old$old"
  # A link while the editor is open behind another app: that app stays in front.
  ui click 340 210; sleep 1.5; note "OLD=$old, the pad again: $(ui front)"; open "bettershot://pin?filepath=$WORK/coast.png"; sleep 1.5; note "OLD=$old, after a link from the pad: $(ui front)"
done
quit; kill "$PAD_PID"; exit 0
