#!/usr/bin/env bash
# Runs inside the emulator job: the app must start, find its location and show a result.
set -e
app=io.github.fellerbuncher.dronecompanion
adb install -r Drone-Companion.apk
adb shell pm grant $app android.permission.ACCESS_FINE_LOCATION
adb shell pm grant $app android.permission.ACCESS_COARSE_LOCATION
adb emu geo fix 5.1214 52.0907
adb logcat -c
adb shell am start -W -n $app/.MainActivity

shows() {
  for _ in $(seq 40); do
    adb emu geo fix 5.1214 52.0907 > /dev/null
    rm -f ui.xml; adb shell rm -f /sdcard/ui.xml
    adb shell uiautomator dump /sdcard/ui.xml > dump.txt 2>&1 && adb shell cat /sdcard/ui.xml > ui.xml && grep -q "$1" ui.xml && return
    sleep 2
  done
  adb exec-out screencap -p > screen-failed.png
  adb logcat -d "*:W" | grep -E "AndroidRuntime|chromium|companion" | tail -80
  echo "== Window in front:"; adb shell dumpsys window | grep -E "mCurrentFocus|mFocusedApp" || true
  echo "== Reading the screen said: $(cat dump.txt)"
  echo "== Text on the screen:"; grep -oE '(text|content-desc|package)="[^"]+"' ui.xml | sort | uniq -c | head -60 || true
  echo "== Apps that crashed or hung:"; adb logcat -d | grep -E "ANR in|FATAL EXCEPTION|Process: " | head -20 || true
  echo "FAILED: the screen does not show: $1"
  exit 1
}

shows "Which drone do you fly"
adb exec-out screencap -p > screen-setup.png
# Fill in the two required numbers, then save.
tap() {
  read -r x y < <(python3 - "$1" <<'P'
import re, sys
node = next(n for n in re.findall("<node [^>]*>", open("ui.xml").read()) if re.search(sys.argv[1], n))
a, b, c, d = map(int, re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', node).groups())
print((a + c) // 2, (b + d) // 2)
P
  )
  adb shell input tap "$x" "$y"
}
tap 'text="[^"]*weight|resource-id="s-grams"'; sleep 1; adb shell input text 249; adb shell input keyevent KEYCODE_TAB; adb shell input text 10
adb shell input keyevent KEYCODE_ENTER
shows "What we checked"
sleep 25
adb exec-out screencap -p > screen-now.png

# The log holds errors of every app on the system. Ours are: lines of our process, crashes of our app,
# and errors that Android's services report back to our app.
uid="$(adb shell pm list packages -U $app | tr -d '\r' | sed -n 's/.*uid://p')"
pid="$(adb shell pidof $app | tr -d '\r')"
[ -n "$uid" ] && [ -n "$pid" ] || { echo "FAILED: the app is not running any more"; exit 1; }
adb logcat -d | tr -d '\r' > log.txt
python3 - "$uid" "$pid" "$app" <<'P'
import re, sys
uid, pid, app = sys.argv[1:]
lines, ours, others = open("log.txt", errors="replace").read().splitlines(), [], []
for i, line in enumerate(lines):
    if not re.search("FATAL EXCEPTION|Uncaught", line):
        continue
    near = "\n".join(lines[i:i + 12])
    mine = (re.match(r"\S+ \S+ +(\d+)", line) or [0, ""])[1] == pid or f"UID {uid}." in line or f"Process: {app}," in near
    (ours if mine else others).append(near)
print(f"Our app is UID {uid}, process {pid}. Errors: {len(ours)} ours, {len(others)} of others.")
for text in ours or others[:2]:
    print(text, "\n")
sys.exit("FAILED: errors in the log" if ours else 0)
P
echo "The app starts and shows a result"
