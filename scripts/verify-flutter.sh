#!/usr/bin/env bash
# Verify the Flutter plugin, then build the example app for each platform.
# Flags: SKIP_ANDROID_BUILD=true and SKIP_IOS_BUILD=true skip one example build
# (used in CI, where each platform gets its own runner).
# FLUTTER_APK_TARGET_PLATFORM limits the debug APK ABIs (for example android-x64).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
FLUTTER_DIR="$ROOT_DIR/flutter"
EXAMPLE_DIR="$FLUTTER_DIR/example"

if [[ -z "${ANDROID_HOME:-}" && -d "$HOME/Library/Android/sdk" ]]; then
  export ANDROID_HOME="$HOME/Library/Android/sdk"
fi

run_with_timeout() {
  local timeout_sec="$1"
  shift
  if command -v timeout >/dev/null 2>&1; then
    timeout "$timeout_sec" "$@"
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$timeout_sec" "$@"
  else
    python3 - "$timeout_sec" "$@" <<'PY'
import os
import signal
import subprocess
import sys

timeout_sec = int(sys.argv[1])
cmd = sys.argv[2:]
proc = subprocess.Popen(cmd, start_new_session=True)
try:
    sys.exit(proc.wait(timeout=timeout_sec))
except subprocess.TimeoutExpired:
    sys.stderr.write(f"\n[verify-flutter] ERROR: Timed out after {timeout_sec}s: {' '.join(cmd)}\n")
    try:
        os.killpg(proc.pid, signal.SIGTERM)
        proc.wait(timeout=5)
    except Exception:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except Exception:
            pass
    sys.exit(124)
PY
  fi
}

echo "[verify-flutter] 1/7 sync-flutter.sh --check"
run_with_timeout 60 "$ROOT_DIR/scripts/sync-flutter.sh" --check

echo "[verify-flutter] 2/7 flutter pub get (plugin)"
(cd "$FLUTTER_DIR" && run_with_timeout 120 flutter pub get)

echo "[verify-flutter] 3/7 dart format --set-exit-if-changed"
(cd "$FLUTTER_DIR" && run_with_timeout 60 dart format --set-exit-if-changed lib test pigeons example/lib)

echo "[verify-flutter] 4/7 flutter analyze"
(cd "$FLUTTER_DIR" && run_with_timeout 120 flutter analyze)

echo "[verify-flutter] 5/7 flutter test"
(cd "$FLUTTER_DIR" && run_with_timeout 180 flutter test)

echo "[verify-flutter] 6/7 flutter build apk --debug (example)"
if [[ "${SKIP_ANDROID_BUILD:-false}" == "true" ]]; then
  echo "[verify-flutter] SKIP_ANDROID_BUILD=true; skipping Android APK build"
else
  # FLUTTER_APK_TARGET_PLATFORM limits the APK ABIs, for example android-x64 so
  # that an x86_64 emulator smoke job can install the artifact of this build.
  APK_ARGS=()
  if [[ -n "${FLUTTER_APK_TARGET_PLATFORM:-}" ]]; then
    APK_ARGS+=(--target-platform "${FLUTTER_APK_TARGET_PLATFORM}")
    echo "[verify-flutter] FLUTTER_APK_TARGET_PLATFORM=${FLUTTER_APK_TARGET_PLATFORM}"
  fi
  (cd "$EXAMPLE_DIR" && run_with_timeout 120 flutter pub get && run_with_timeout 900 flutter build apk --debug ${APK_ARGS[@]+"${APK_ARGS[@]}"})
fi

echo "[verify-flutter] 7/7 flutter build ios --simulator --no-codesign (example)"
if [[ "${SKIP_IOS_BUILD:-false}" == "true" ]]; then
  echo "[verify-flutter] SKIP_IOS_BUILD=true; skipping iOS simulator build"
else
  (cd "$EXAMPLE_DIR" && run_with_timeout 900 flutter build ios --simulator --no-codesign)
fi

echo "[verify-flutter] OK"
