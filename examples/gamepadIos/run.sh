#!/usr/bin/env bash
# Builds this app and runs it in a new iPhone simulator, which it deletes again. Needs Xcode.
# Run from the repository, with msc on PATH.
set -euo pipefail
repo=$PWD; o=$repo/out/gamepadIos; rm -rf "$o"; mkdir -p "$o"
start=$(date +%s); at() { echo "$(( $(date +%s) - start )) s: $*"; }
msc build cli/main.ms --output="$o/ion" > "$o/ion.log" 2>&1 || { tail -20 "$o/ion.log"; exit 1; }
"$o/ion" generate examples/gamepadIos/project.ms "$o/project" > "$o/generate.log" 2>&1 || { cat "$o/generate.log"; exit 1; }
read -r runtime type < <(xcrun simctl list runtimes --json | python3 -c '
import json, sys
runtime = [r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and "iOS" in r["name"]][-1]
print(runtime["identifier"], [d["identifier"] for d in runtime["supportedDeviceTypes"] if d["name"].startswith("iPhone")][-1])')
device=$(xcrun simctl create "Ion gamepad probe" "$type" "$runtime")
trap 'xcrun simctl shutdown $device > /dev/null 2>&1 || true; xcrun simctl delete $device' EXIT
xcrun simctl boot "$device"
xcodebuild -project "$o/project/IonGamepad.xcodeproj" -target IonGamepad -jobs 2 -configuration Debug -sdk iphonesimulator -arch arm64 \
	CODE_SIGN_IDENTITY=- SYMROOT="$o/products" OBJROOT="$o/objects" build > "$o/xcodebuild.log" 2>&1 || { grep -E -A3 "error:|Undefined symbols" "$o/xcodebuild.log" | head -40; exit 1; }
at "app built"
xcrun simctl bootstatus "$device" -b > /dev/null; at "simulator ready"
xcrun simctl install "$device" "$o/products/Debug-iphonesimulator/IonGamepad.app"
xcrun simctl launch --console "$device" dev.ion.IonGamepad > "$o/console.log" 2>&1 & launch=$!
for _ in $(seq 40); do grep -q "IonGamepad: end" "$o/console.log" && break; kill -0 $launch 2>/dev/null || break; sleep 0.5; done
kill $launch 2>/dev/null || true
sed -n 's/^IonGamepad: //p' "$o/console.log" | tr -d '\r' > "$o/lines"
fail=0
while IFS= read -r want; do
	if grep -q -- "$want" "$o/lines"; then echo "PASS $want"; else echo "FAIL $want"; fail=1; fi
done <<'WANT'
^connected standard .*STANDARD GAMEPAD
^axes 0.00 0.00 0.00 0.00 buttons 0=1.00$
^axes 1.00 0.00 0.00 0.00 buttons$
^axes 0.00 0.00 0.00 -1.00 buttons$
^axes 0.00 0.00 0.00 0.00 buttons 14=1.00$
^disconnected false$
WANT
at "done"
[ $fail = 0 ] && echo "gamepadIos: all PASS" || { echo "--- console"; tail -40 "$o/console.log"; echo "gamepadIos: FAIL"; exit 1; }
