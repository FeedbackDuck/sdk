#!/usr/bin/env bash
# Boot the newest iPhone simulator, install an example app, and run its Maestro
# flow. Usage: ios-smoke.sh <flutter|react-native> [app-path]
# The app path defaults to the build output of verify-flutter.sh or of
# verify-react-native.sh with RN_IOS_CONFIGURATION=Release and
# RN_IOS_DERIVED_DATA_PATH=build.
set -euo pipefail

wrapper="${1:?usage: ios-smoke.sh <flutter|react-native> [app-path]}"
case "$wrapper" in
  flutter)
    flow=flutter/example/.maestro/smoke.yaml
    app_glob="flutter/example/build/ios/iphonesimulator/*.app"
    export APP_ID=com.eslamx.feedbackduck.example.feedbackDuckExample
    ;;
  react-native)
    flow=react-native/example/.maestro/smoke.yaml
    app_glob="react-native/example/ios/build/Build/Products/Release-iphonesimulator/*.app"
    export APP_ID=com.eslamx.feedbackduck.reactnative.example
    ;;
  *)
    echo "[ios-smoke] Unknown wrapper: $wrapper" >&2
    exit 2
    ;;
esac

app="${2:-}"
if [ -z "$app" ]; then
  app="$(python3 - "$app_glob" <<'PY'
import glob
import sys

apps = sorted(glob.glob(sys.argv[1]))
if not apps:
    raise SystemExit(f"No .app bundle found for {sys.argv[1]}")
print(apps[0])
PY
  )"
fi
if [ ! -d "$app" ]; then
  echo "[ios-smoke] App bundle not found: $app" >&2
  exit 1
fi
echo "[ios-smoke] App: $app"

udid="${SIM_UDID:-}"
if [ -n "$udid" ]; then
  if ! xcrun simctl list devices available -j | python3 -c "import json,sys; u=sys.argv[1]; d=json.load(sys.stdin)['devices']; sys.exit(0 if any(dev.get('udid')==u and dev.get('isAvailable', True) for devs in d.values() for dev in devs) else 1)" "$udid"; then
    echo "[ios-smoke] SIM_UDID=$udid is unavailable; falling back to dynamic selection" >&2
    udid=""
  fi
fi
if [ -z "$udid" ]; then
  udid="$(python3 - <<'PY'
import json
import re
import subprocess

data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
runtimes = data["devices"]


def ios_version(key):
    match = re.search(r"iOS-(\d+)-(\d+)", key)
    return tuple(int(part) for part in match.groups()) if match else (0, 0)


available = {key: value for key, value in runtimes.items() if "iOS-" in key and value}
if not available:
    raise SystemExit("No available iOS simulators")

for runtime in sorted(available, key=ios_version, reverse=True):
    for device in available[runtime]:
        if device["name"].startswith("iPhone") and device.get("state") in ("Booted", "Booting"):
            print(device["udid"])
            raise SystemExit(0)

runtime = max(available, key=ios_version)
iphones = [device for device in available[runtime] if device["name"].startswith("iPhone")]
if not iphones:
    raise SystemExit(f"No iPhone simulators in {runtime}")


def model_rank(device):
    numbers = [int(value) for value in re.findall(r"\d+", device["name"])]
    return (numbers[:1], "Pro" not in device["name"], device["name"])


print(max(iphones, key=model_rank)["udid"])
PY
  )"
fi

echo "[ios-smoke] Waiting for simulator $udid"
xcrun simctl boot "$udid" 2>/dev/null || true
python3 - "$udid" "${SIM_BOOT_TIMEOUT_SEC:-420}" <<'PY'
import subprocess
import sys

udid, timeout = sys.argv[1], int(sys.argv[2])
try:
    subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"], timeout=timeout, check=True)
except subprocess.TimeoutExpired:
    sys.stderr.write(f"[ios-smoke] ERROR: simulator boot timed out after {timeout}s\n")
    sys.exit(124)
PY
xcrun simctl install "$udid" "$app"

mkdir -p artifacts
cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then
    xcrun simctl io "$udid" screenshot "artifacts/ios-${wrapper}-device.png" || true
  fi
  if [ "${KEEP_SIM_BOOTED:-false}" != "true" ]; then
    xcrun simctl shutdown "$udid" || true
  fi
  exit "$rc"
}
trap cleanup EXIT

echo "[ios-smoke] Running Maestro flow $flow"
MAESTRO_TIMEOUT_SEC="${MAESTRO_TIMEOUT_SEC:-420}" \
  python3 .github/scripts/maestro-run.py "$flow" "$udid"