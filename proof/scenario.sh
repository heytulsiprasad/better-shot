#!/bin/bash
# A first scenario that shows how the kit works: a fullscreen capture with the shortcut, its card, and the history bar.
. proof/lib.sh
fresh; launch
note "screen (width height menu-bar scale): $(ui size)"
film 01-history 16
ui key 20 cmd,shift            # ⌘⇧3
note "card after $(ui wait BetterShot 100 100) ms"; sleep 1; shot 01-card
note "saved: $(ls "$SAVES")"
for round in 1 2; do
  ui key 4 cmd,shift           # ⌘⇧H
  note "history bar after $(ui wait BetterShot 1900 200) ms"; sleep 1; shot 02-history-$round
  ui windows BetterShot > "$OUT/windows-$round.txt"
  ui key 53; note "closed after $(ui gone BetterShot 1900 200) ms"
done
cut
ui ax tree BetterShot 8 > "$OUT/tree.txt"
alive
