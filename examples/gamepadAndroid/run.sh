#!/usr/bin/env bash
# Builds this app and drives it on a headless Android 36 emulator with an Xbox 360 pad the kernel makes
# (the emulator's `uinput` command).
# Run from the repository, with msc on PATH, the Android SDK in ANDROID_HOME and an AVD named by ION_ANDROID_AVD.
set -euo pipefail
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
repo=$PWD; o=$repo/out/gamepadAndroid; rm -rf "$o"; mkdir -p "$o"
serial=emulator-5586; adb="$ANDROID_HOME/platform-tools/adb -s $serial"; app=dev.ion.IonGamepad
if $ANDROID_HOME/platform-tools/adb devices | grep -q $serial; then echo "$serial is in use"; exit 1; fi
start=$(date +%s); at() { echo "$(( $(date +%s) - start )) s: $*"; }
"$ANDROID_HOME/emulator/emulator" -avd "${ION_ANDROID_AVD:-Pixel_9_Pro}" -port 5586 -read-only -no-window -no-audio -no-snapshot-save -no-boot-anim > "$o/emulator.log" 2>&1 &
emulator=$!; trap 'kill $emulator 2>/dev/null || true' EXIT
msc build cli/main.ms --output="$o/ion" > "$o/ion.log" 2>&1 || { tail -20 "$o/ion.log"; exit 1; }
("$o/ion" generate examples/gamepadAndroid/project.ms "$o/project" && cd "$o/project" && ./gradlew --no-daemon --console=plain assembleDebug) > "$o/build.log" 2>&1 || { tail -40 "$o/build.log"; exit 1; }
at "app built"
$adb wait-for-device
until [ "$($adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do [ $(( $(date +%s) - start )) -lt 420 ] || { echo "the emulator did not boot"; exit 1; }; sleep 1; done
at "emulator booted"

pad() {
	echo '{"id":1,"command":"register","name":"Ion kernel pad","vid":1118,"pid":654,"bus":"usb","ff_effects_max":1,"configuration":[{"type":"UI_SET_EVBIT","data":[1,3,21]},{"type":"UI_SET_KEYBIT","data":[304,305,307,308,310,311,314,315,316,317,318]},{"type":"UI_SET_ABSBIT","data":[0,1,2,3,4,5,16,17]},{"type":"UI_SET_FFBIT","data":[80]}],"abs_info":[{"code":0,"info":{"value":0,"minimum":-32768,"maximum":32767,"fuzz":0,"flat":0,"resolution":0}},{"code":1,"info":{"value":0,"minimum":-32768,"maximum":32767,"fuzz":0,"flat":0,"resolution":0}},{"code":2,"info":{"value":0,"minimum":0,"maximum":255,"fuzz":0,"flat":0,"resolution":0}},{"code":3,"info":{"value":0,"minimum":-32768,"maximum":32767,"fuzz":0,"flat":0,"resolution":0}},{"code":4,"info":{"value":0,"minimum":-32768,"maximum":32767,"fuzz":0,"flat":0,"resolution":0}},{"code":5,"info":{"value":0,"minimum":0,"maximum":255,"fuzz":0,"flat":0,"resolution":0}},{"code":16,"info":{"value":0,"minimum":-1,"maximum":1,"fuzz":0,"flat":0,"resolution":0}},{"code":17,"info":{"value":0,"minimum":-1,"maximum":1,"fuzz":0,"flat":0,"resolution":0}}]}'
	sleep 3
	for e in 1,304,1 1,304,0 3,0,32767 3,0,0 3,4,-32768 3,4,0 3,2,128 3,2,0 3,16,-1 3,16,0 1,315,1 1,315,0; do
		echo "{\"id\":1,\"command\":\"inject\",\"events\":[$e,0,0,0]}"; sleep 0.3
	done
	sleep 0.5
}
$adb install "$o/project/app/build/outputs/apk/debug/app-debug.apk" > "$o/install.log" 2>&1 || { cat "$o/install.log"; exit 1; }
$adb logcat -c; $adb shell am start -W -n $app/dev.metascript.app.MainActivity > /dev/null; sleep 2
pad | $adb shell uinput - > "$o/uinput.log" 2>&1 || true
sleep 2
$adb logcat -d -s IonGamepad | sed -n 's/.*IonGamepad: //p' > "$o/lines"
if $adb logcat -d -b crash | grep -q "$app"; then echo "FAIL the app crashed"; $adb logcat -d -b crash | head -20; exit 1; fi
fail=0
while IFS= read -r want; do
	if grep -qF -- "$want" "$o/lines"; then echo "PASS $want"; else echo "FAIL $want"; fail=1; fi
done <<'WANT'
connected Ion kernel pad (STANDARD GAMEPAD Vendor: 045e Product: 028e)
axes 0.00 0.00 0.00 0.00 buttons 0=1.00
axes 1.00 0.00 0.00 0.00 buttons
axes 0.00 0.00 0.00 -1.00 buttons
axes 0.00 0.00 0.00 0.00 buttons 6=0.50
axes 0.00 0.00 0.00 0.00 buttons 14=1.00
axes 0.00 0.00 0.00 0.00 buttons 9=1.00 rumble true
disconnected false
WANT
at "done"
[ $fail = 0 ] || { echo "--- log"; cat "$o/lines"; echo "--- uinput"; tail -5 "$o/uinput.log"; }
[ $fail = 0 ] && echo "gamepadAndroid: all PASS" || { echo "gamepadAndroid: FAIL"; exit 1; }
