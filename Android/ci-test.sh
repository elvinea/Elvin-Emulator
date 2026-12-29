#!/bin/sh
# Runs inside the simulated phone step of the Android workflow.
cd "$(dirname "$0")"
# The simulated phone sometimes stops answering. Nothing here may wait for it for ever.
adb() { timeout -k 5 "$T" adb "$@"; }
T=120
# System pop-ups on the simulated phone would block the test's touches
adb shell settings put global hide_error_dialogs 1
adb shell settings put secure immersive_mode_confirmations confirmed
adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS > /dev/null
sleep 20
adb install -r -t app/build/outputs/apk/debug/app-debug.apk
adb install -r -t app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb logcat -c
T=900; adb shell am instrument -w -e timeout_msec 240000 com.elvinea.emulator.test/androidx.test.runner.AndroidJUnitRunner | tee /tmp/out/tests.txt
T=120
adb shell uptime
adb logcat -d | grep -E "FRAMES|AndroidRuntime|DEBUG  |System.err" | tail -300 > /tmp/out/logcat.txt
adb pull /sdcard/Android/data/com.elvinea.emulator/shots /tmp/out/shots || true
# The signed release build must start too
adb uninstall com.elvinea.emulator > /dev/null; adb install /tmp/GameShelf.apk && adb shell am start -W -n com.elvinea.emulator/.MainActivity && sleep 4
adb exec-out screencap -p > /tmp/out/release.png
adb shell pidof com.elvinea.emulator || { echo "release build is not running"; exit 1; }
grep -q "^OK (" /tmp/out/tests.txt
