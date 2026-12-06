#!/usr/bin/env bash
# Runs inside reactivecircus/android-emulator-runner. Usage: android-smoke.sh <flutter|react-native>
set -euo pipefail
wrapper="$1"
if [ "$wrapper" = "flutter" ]; then
  flow=flutter/example/.maestro/smoke.yaml
  apk=flutter/example/build/app/outputs/flutter-apk/app-debug.apk
else
  flow=react-native/example/.maestro/smoke.yaml
  apk=react-native/example/android/app/build/outputs/apk/release/app-release.apk
fi
mkdir -p "$GITHUB_WORKSPACE/artifacts"
adb install -r "$apk"
set +e
python3 .github/scripts/maestro-run.py "$flow"
status=$?
set -e
if [ "$status" -ne 0 ]; then
  adb exec-out screencap -p > "$GITHUB_WORKSPACE/artifacts/android-device.png" || true
  adb logcat -d > "$GITHUB_WORKSPACE/artifacts/logcat.txt" || true
fi
exit "$status"
