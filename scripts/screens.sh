#!/bin/bash
# Takes a picture of every screen of the demo in a simulator: scripts/screens.sh <Robbie.app> <folder>
set -uo pipefail
app=$1; out=$2; mkdir -p "$out"
phone=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
found = [d for runtime, ds in sorted(json.load(sys.stdin)['devices'].items()) if 'iOS' in runtime for d in ds if 'iPhone' in d['name']]
best = [d for d in found if 'Pro Max' in d['name']] or found
print(best[-1]['udid'], best[-1]['name'].replace(' ', '-'))")
id=${phone%% *}; echo "Simulator: $phone"
# With a hardware keyboard connected the software one, which covers the screen, never shows.
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
xcrun simctl boot "$id"; xcrun simctl bootstatus "$id" -b >/dev/null
# The keyboard's one-time tip would cover the search screen.
for domain in com.apple.keyboard.preferences com.apple.Preferences; do
  xcrun simctl spawn "$id" defaults write $domain DidShowContinuousPathIntroduction -bool true
done
xcrun simctl status_bar "$id" override --time 9:41 --batteryLevel 100 --batteryState charged
xcrun simctl install "$id" "$app" || exit 1
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")
# The demo writes a screen's name here once it is up with its data.
ready="$(xcrun simctl get_app_container "$id" "$bundle" data)/Documents/screen-ready"
SECONDS=0
for look in light dark; do
  xcrun simctl ui "$id" appearance $look
  for screen in pair home all-notes note written write inbox settings review known search graph missions new-mission mission questions suggestions delete-note correct-last correct-long write-long write-long-ax new-mission-typing answer cite withdraw pairing-code recording rename home-several move-mission move-confirm name-voices; do
    xcrun simctl terminate "$id" "$bundle" 2>/dev/null
    rm -f "$ready"
    size=(); [ $screen = write-long-ax ] && size=(-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL)
    if ! xcrun simctl launch "$id" "$bundle" -robbie-demo -robbie-screen $screen ${size[@]+"${size[@]}"} >/dev/null; then
      echo "::error::$screen did not launch"; continue
    fi
    # Less patience late in a run, which should end in about fifteen minutes.
    tries=60; [ $SECONDS -gt 600 ] && tries=30
    until [ "$(head -n 1 "$ready" 2>/dev/null)" = "$screen" ]; do
      if [ $((tries -= 1)) -lt 0 ]; then echo "::error::$screen ($look) did not appear"; break; fi
      sleep 0.5
    done
    # The typing screens also say where the cursor ended up.
    caret=$(tail -n +2 "$ready" 2>/dev/null)
    if [ -n "$caret" ]; then
      echo "$screen ($look): $caret"
      case $caret in *CARET-VISIBLE=no*) echo "::error::$screen ($look): the cursor is not visible" ;; esac
    fi
    xcrun simctl io "$id" screenshot "$out/$screen-$look.png" >/dev/null 2>&1
    xcrun simctl spawn "$id" launchctl list | grep "$bundle" >/dev/null || echo "::error::$screen ($look) is not running"
  done
done
for report in ~/Library/Logs/DiagnosticReports/Robbie*.ips; do
  [ -e "$report" ] && echo "::error::crash: $(tail -n +2 "$report" | python3 -c "
import json, sys
r = json.load(sys.stdin); t = r['threads'][r.get('faultingThread', 0)]
print(r.get('exception'), r.get('asi'), [f.get('symbol') for f in t['frames'][:14]])" | cut -c1-1500)"
done
exit 0
