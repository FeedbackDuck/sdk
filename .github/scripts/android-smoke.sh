#!/usr/bin/env bash
# Runs inside reactivecircus/android-emulator-runner.
# Usage: android-smoke.sh <flutter|react-native> [apk-path]
# CI passes the APK that a build job uploaded. The path argument makes the smoke
# job install a prebuilt APK and skip its own build.
set -euo pipefail
wrapper="$1"
if [ "$wrapper" = "flutter" ]; then
  flow=flutter/example/.maestro/smoke.yaml
  export APP_ID=com.eslamx.feedbackduck.example.feedback_duck_example
  default_apk=flutter/example/build/app/outputs/flutter-apk/app-debug.apk
else
  flow=react-native/example/.maestro/smoke.yaml
  export APP_ID=com.eslamx.feedbackduck.reactnative.example
  default_apk=react-native/example/android/app/build/outputs/apk/release/app-release.apk
fi
apk="${2:-$default_apk}"
if [ ! -f "$apk" ]; then
  echo "[android-smoke] APK not found: $apk" >&2
  exit 1
fi
mkdir -p "$GITHUB_WORKSPACE/artifacts"

# CI emulators can drop off adb ("device offline") shortly after boot.
# Wait until the package manager answers, then retry the flow on a dropped device.
wait_for_device() {
  adb wait-for-device
  for _ in $(seq 1 60); do
    if adb shell pm path android >/dev/null 2>&1; then return 0; fi
    sleep 2
  done
  echo "[android-smoke] package manager did not answer in 120s" >&2
  return 1
}

wait_for_device
sleep 10
adb install -r "$apk" || { wait_for_device; adb install -r "$apk"; }
status=1
for attempt in 1 2 3; do
  set +e
  python3 .github/scripts/maestro-run.py "$flow"
  status=$?
  set -e
  [ "$status" -eq 0 ] && break
  echo "[android-smoke] attempt $attempt failed (exit $status)" >&2
  [ "$attempt" -lt 3 ] || break
  wait_for_device
  sleep 10
done
if [ "$status" -ne 0 ]; then
  adb exec-out screencap -p > "$GITHUB_WORKSPACE/artifacts/android-${wrapper}-device.png" || true
  adb logcat -d > "$GITHUB_WORKSPACE/artifacts/logcat-${wrapper}.txt" || true
fi
exit "$status"
