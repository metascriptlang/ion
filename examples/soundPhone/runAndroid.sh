#!/usr/bin/env bash
# Builds this app and runs it on a headless Android 36 emulator: it goes home and back, then home, frozen as the
# system freezes an app in the background, and back.
# Run from the repository, with msc on PATH, the Android SDK in ANDROID_HOME and an AVD named by ION_ANDROID_AVD.
set -euo pipefail
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
repo=$PWD; o=$repo/out/soundPhone/android; rm -rf "$o"; mkdir -p "$o"
serial=emulator-5586; adb="$ANDROID_HOME/platform-tools/adb -s $serial"; app=dev.ion.IonSoundDroid
if $ANDROID_HOME/platform-tools/adb devices | grep -q $serial; then echo "$serial is in use"; exit 1; fi
start=$(date +%s); at() { echo "$(( $(date +%s) - start )) s: $*"; }
"$ANDROID_HOME/emulator/emulator" -avd "${ION_ANDROID_AVD:-Pixel_9_Pro}" -port 5586 -read-only -no-window -no-audio -no-snapshot-save -no-boot-anim > "$o/emulator.log" 2>&1 &
emulator=$!; trap 'kill $emulator 2>/dev/null || true' EXIT
msc build cli/main.ms --output="$o/ion" > "$o/ion.log" 2>&1 || { tail -20 "$o/ion.log"; exit 1; }
("$o/ion" generate examples/soundPhone/project.ms "$o/project" && cd "$o/project" && ./gradlew --no-daemon --console=plain assembleDebug) > "$o/build.log" 2>&1 || { tail -40 "$o/build.log"; exit 1; }
at "app built"
$adb wait-for-device
until [ "$($adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do [ $(( $(date +%s) - start )) -lt 420 ] || { echo "the emulator did not boot"; exit 1; }; sleep 1; done
at "emulator booted"

$adb install "$o/project/app/build/outputs/apk/debug/app-debug.apk" > "$o/install.log" 2>&1 || { cat "$o/install.log"; exit 1; }
lines() { $adb logcat -d -s IonSound | sed -n 's/.*IonSound: //p'; }
until_line() { for _ in $(seq 120); do lines | grep -q "$1" && return; sleep 0.5; done; echo "FAIL no line: $1"; }
front() { $adb shell am start -W -n $app/dev.metascript.app.MainActivity > /dev/null; }
players() { $adb shell dumpsys audio | grep "u/pid:.*/$pid " | grep -o "state:[a-z]*" | sort -u | tr '\n' ' '; }
$adb logcat -c; front; pid=$($adb shell pidof $app | tr -d '\r')
until_line ready; echo "players in front $(players)" > "$o/players"
$adb shell input keyevent HOME; sleep 3; echo "players at home $(players)" >> "$o/players"; front; until_line "back 1 plays"
$adb shell input keyevent HOME; sleep 2; $adb shell am freeze --sticky $app >> "$o/players" 2>&1; sleep 6; $adb shell am unfreeze --sticky $app >> "$o/players" 2>&1; front; until_line 'end$'
lines > "$o/lines"; cat "$o/players" >> "$o/lines"
if $adb logcat -d -b crash | grep -q "$app"; then echo "FAIL the app crashed"; $adb logcat -d -b crash | head -20; exit 1; fi
fail=0
while IFS= read -r want; do
	if grep -q -- "$want" "$o/lines"; then echo "PASS $want"; else echo "FAIL $want"; fail=1; fi
done <<'WANT'
^refused loadSound assets/audio/missing.mp3: 
^loaded assets/audio/tap.ogg 1 s$
^loaded assets/audio/music.mp3 12[.0-9]* s$
^ended 9 at once$
^first heard after [0-9]* ms, session none$
^heard again after [0-9]* ms$
^looping playing=true past the seam=true volume=0.002$
^players in front .*state:started
^return [0-9]* after [0-9]* s held=true
^back 1 plays on=true$
^back 2 plays on=true$
^stopped playing=false at 0$
^web ended 9 at once$
^web stream plays, 12[.0-9]* s long$
^web running past the seam=true$
^web return 1 held=true$
^web return 2 held=true$
^web back 1 plays on=true$
^web back 2 plays on=true$
WANT
if grep "^players at home" "$o/lines" | grep -q started; then echo "FAIL an output is open at home"; fail=1; else echo "PASS no output is open at home"; fi
grep " after [0-9]* ms" "$o/lines"
if grep "held=false" "$o/lines"; then echo "FAIL a sound went on while the app was away"; fail=1; else echo "PASS every return found the sound where it was"; fi
at "done"
[ $fail = 0 ] && echo "soundPhone Android: all PASS" || { echo "--- log"; cat "$o/lines"; $adb logcat -d | grep -iE "aaudio|AudioTrack" | tail -20; echo "soundPhone Android: FAIL"; exit 1; }
