#!/bin/bash
W="$(mktemp -d)"; for p in ui pad probe; do swiftc -O proof/$p.swift -o "$W/$p" || exit 1; done
mv "$W/pad" "$W/Pad"; mv "$W/probe" "$W/Probe"
ask() { echo "$1" >&3; sleep "${2:-1}"; }
letter() { local before after; before=$(wc -c < "$W/pad.txt"); "$W/ui" type "x"; sleep 0.7; after=$(wc -c < "$W/pad.txt"); [ $after -gt $before ] && echo "    a letter reaches the app in front" || echo "    THE LETTER IS LOST"; }
begin() {
  echo "=== $1, rule $2"; : > "$W/pad.txt"; "$W/Pad" "$W/pad.txt" 300 300 700 300 > /dev/null 2>&1 & PAD=$!; "$W/ui" wait Pad 100 100 > /dev/null; sleep 1
  rm -f "$W/in"; mkfifo "$W/in"; "$W/Probe" "$2" < "$W/in" & PROBE=$!; exec 3> "$W/in"; sleep 2; letter
}
end() { exec 3>&-; sleep 0.5; kill $PAD $PROBE 2> /dev/null; wait 2> /dev/null; }
for rule in always front; do
  begin "bar by shortcut, recording, stop" $rule; ask deck; letter; ask pick 1.5; ask start 1.5; letter; ask stop; letter; ask card; letter; end
  begin "the same without cards" $rule; ask pick 1.5; ask start 1.5; letter; ask stop; letter; end
  begin "bar that opens with the app, a click in it, recording, stop" $rule; ask deck; ask bar; ask "key bar"; ask "out and in"; letter; ask stop; letter; end
  begin "a pin gets a click, then Escape, with a card there" $rule; ask deck; ask pin; ask "key pin"; ask escape; letter; end
  begin "a pin gets a click, then Escape, with the bar of a recording there" $rule; ask bar; ask pin; ask "key pin"; ask escape; letter; end
  begin "the share menu asks for the keyboard" $rule; ask deck; ask share 1.5; end
done
