#!/bin/bash
# keys.sh <label> <app> : which way of starting the app, and which kind of alert window, lets Escape reach the question?
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "runs only on a throwaway GitHub machine"; exit 1; }
label="$1"; app="$2"; out="$PWD/evidence/$label"; work="$(mktemp -d)"; mkdir -p "$out"
lib="$HOME/Library/Application Support/BetterShot"; saves="$HOME/Pictures/BetterShot"
swiftc -O proof/gen.swift -o "$work/gen" & swiftc -O proof/ui.swift -o "$work/ui" &
clang -dynamiclib -fobjc-arc -framework AppKit proof/icon.m proof/panel.m -o "$work/icon.dylib" & wait
ui() { "$work/ui" "$@"; }
note() { echo "$*" | tee -a "$out/notes.txt"; }
shot() { screencapture -x "$out/$1.png"; }
pref() { defaults write com.bettershot.app "$@"; }
"$work/gen" "$lib" "$saves" 40
pref bs_onboardingSeenVersion -int 2; pref bs_releaseNotesSeenVersion 99.0.0; pref bs_showCaptureBarAtLaunch -bool false
pref includeAppWindowsInCaptures -bool true
db="/Library/Application Support/com.apple.TCC/TCC.db"
sudo sqlite3 "$db" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags) values ('kTCCServiceScreenCapture','com.bettershot.app',0,2,4,1,'UNUSED',0);" 2>&1 | tee -a "$out/notes.txt"
stop() { pkill -x BetterShot; sleep 1.5; }
question() { # name
  ui key 4 cmd,shift; ui wait BetterShot 1900 200 3000 > /dev/null; sleep 0.8; ui key 124; sleep 0.2; ui key 51
  local open; open=$(ui wait BetterShot 200 90 4000 900); sleep 0.5; shot "$1-question"; local before; before=$(ui front)
  ui key 53; note "$1: question after $open ms, $before, Escape closed it after $(ui gone BetterShot 200 90 1500 900) ms"
}
selector() { ui key 21 cmd,shift; local open; open=$(ui wait BetterShot 1900 1000 4000); sleep 0.6; shot "$1-selector"; ui key 53; note "$1: selector after $open ms, $(ui front), Escape closed it after $(ui gone BetterShot 1900 1000 1500) ms"; }
"$app/Contents/MacOS/BetterShot" > /dev/null 2>&1 & sleep 4; selector exec; stop
DYLD_INSERT_LIBRARIES="$work/icon.dylib" "$app/Contents/MacOS/BetterShot" > /dev/null 2>&1 & sleep 4; question exec; stop
ALERT_PANEL=1 DYLD_INSERT_LIBRARIES="$work/icon.dylib" "$app/Contents/MacOS/BetterShot" > /dev/null 2>&1 & sleep 4; question panel; stop
open -n --env DYLD_INSERT_LIBRARIES="$work/icon.dylib" "$app"; sleep 5; question open; stop
open -n "$app"; sleep 5; selector open; stop
DYLD_INSERT_LIBRARIES="$work/icon.dylib" "$app/Contents/MacOS/BetterShot" > /dev/null 2>&1 & sleep 4
ui key 4 cmd,shift; ui wait BetterShot 1900 200 3000 > /dev/null; sleep 1; ui right 490 140; sleep 1; shot menu-open; ui key 126; sleep 0.3; shot menu-last; ui key 36
note "menu: question after $(ui wait BetterShot 200 90 4000 900) ms"; shot menu-question; stop
exit 0
