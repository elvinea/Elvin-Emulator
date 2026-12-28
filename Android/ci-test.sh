#!/bin/sh
# Runs inside the simulated phone step of the Android workflow.
cd "$(dirname "$0")"
adb install -r -t app/build/outputs/apk/debug/app-debug.apk
adb install -r -t app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb logcat -c
adb shell am instrument -w com.elvinea.emulator.test/androidx.test.runner.AndroidJUnitRunner | tee /tmp/out/tests.txt
adb logcat -d | grep -E "FRAMES|AndroidRuntime|DEBUG  |System.err|elvinea" | tail -300 > /tmp/out/logcat.txt
adb pull /sdcard/Android/data/com.elvinea.emulator/shots /tmp/out/shots || true
# The signed release build must start too
adb uninstall com.elvinea.emulator > /dev/null; adb install /tmp/ElvinEmulator.apk && adb shell am start -W -n com.elvinea.emulator/.MainActivity && sleep 4
adb exec-out screencap -p > /tmp/out/release.png
adb shell pidof com.elvinea.emulator || { echo "release build is not running"; exit 1; }
grep -q "^OK (" /tmp/out/tests.txt
