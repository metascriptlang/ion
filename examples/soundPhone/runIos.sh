#!/usr/bin/env bash
# Builds this app and runs it in a new iPhone simulator, which it deletes again. Needs Xcode.
# Run from the repository, with msc on PATH.
set -euo pipefail
repo=$PWD; o=$repo/out/soundPhone/ios; rm -rf "$o"; mkdir -p "$o"
start=$(date +%s); at() { echo "$(( $(date +%s) - start )) s: $*"; }
msc build cli/main.ms --output="$o/ion" > "$o/ion.log" 2>&1 || { tail -20 "$o/ion.log"; exit 1; }
"$o/ion" generate examples/soundPhone/project.ms "$o/project" > "$o/generate.log" 2>&1 || { cat "$o/generate.log"; exit 1; }
read -r runtime type < <(xcrun simctl list runtimes --json | python3 -c '
import json, sys
runtime = [r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and "iOS" in r["name"]][-1]
print(runtime["identifier"], [d["identifier"] for d in runtime["supportedDeviceTypes"] if d["name"].startswith("iPhone")][-1])')
device=$(xcrun simctl create "Ion sound probe" "$type" "$runtime")
trap 'xcrun simctl shutdown $device > /dev/null 2>&1 || true; xcrun simctl delete $device' EXIT
xcrun simctl boot "$device"
xcodebuild -project "$o/project/IonSound.xcodeproj" -target IonSound -jobs 2 -configuration Debug -sdk iphonesimulator -arch arm64 \
	CODE_SIGN_IDENTITY=- SYMROOT="$o/products" OBJROOT="$o/objects" build > "$o/xcodebuild.log" 2>&1 || { grep -E -A3 "error:|Undefined symbols" "$o/xcodebuild.log" | head -40; exit 1; }
at "app built"
xcrun simctl bootstatus "$device" -b > /dev/null; at "simulator ready"
xcrun simctl install "$device" "$o/products/Debug-iphonesimulator/IonSound.app"
xcrun simctl launch --console "$device" dev.ion.IonSound > "$o/console.log" 2>&1 & launch=$!
until_line() { for _ in $(seq 120); do grep -q "IonSound: $1" "$o/console.log" && return; sleep 0.5; done; echo "FAIL no line: $1"; }
leave() { xcrun simctl launch "$device" com.apple.Preferences > /dev/null; sleep "$1"; xcrun simctl launch "$device" dev.ion.IonSound > /dev/null; }
until_line ready
leave 3; until_line "back 1 plays"
leave 8; until_line 'end$'
kill $launch 2>/dev/null || true
sed -n 's/^IonSound: //p' "$o/console.log" | tr -d '\r' > "$o/lines"
fail=0
while IFS= read -r want; do
	if grep -q -- "$want" "$o/lines"; then echo "PASS $want"; else echo "FAIL $want"; fail=1; fi
done <<'WANT'
^refused loadSound assets/audio/missing.mp3: 
^loaded assets/audio/tap.ogg 1 s$
^loaded assets/audio/music.mp3 12[.0-9]* s$
^ended 9 at once$
^first heard after [0-9]* ms, session AVAudioSessionCategoryAmbient$
^heard again after [0-9]* ms$
^looping playing=true past the seam=true volume=0.002$
^interrupted held=true$
^interruption over plays on=true$
^return [0-9]* after [0-9]* s held=true
^back 1 plays on=true$
^back 2 plays on=true$
^stopped playing=false at 0$
^web ended 9 at once$
^web stream plays, 12[.0-9]* s long$
^web running past the seam=true$
^web interrupted held=true$
^web running after it, plays on=true$
^web return 1 held=true$
^web return 2 held=true$
^web back 1 plays on=true$
^web back 2 plays on=true$
WANT
grep " after [0-9]* ms" "$o/lines"
if grep "held=false" "$o/lines"; then echo "FAIL a sound went on while the app was away"; fail=1; else echo "PASS every return found the sound where it was"; fi
at "done"
[ $fail = 0 ] && echo "soundPhone iOS: all PASS" || { echo "--- console"; tail -40 "$o/console.log"; echo "soundPhone iOS: FAIL"; exit 1; }
