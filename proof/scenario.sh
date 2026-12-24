#!/bin/bash
# A first scenario that shows how the kit works: a fullscreen capture with the shortcut, its card, and the history bar.
. proof/lib.sh
fresh; launch
note "screen (width height menu-bar scale): $(ui size)"
ui key 20 cmd,shift            # ⌘⇧3
sleep 3; shot 01-card
note "saved: $(ls "$SAVES")"
film 02-history 8; ui key 4 cmd,shift; sleep 2; shot 02-history; ui key 53; cut
ui windows BetterShot | tee "$OUT/windows.txt"
ui ax tree BetterShot 8 > "$OUT/tree.txt"
alive
