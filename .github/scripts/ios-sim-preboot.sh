#!/usr/bin/env bash
# Pick the newest available iPhone simulator and start booting it in the
# background so CoreLocationMigrator and data migration overlap with tool
# installs and builds. Exports SIM_UDID to GITHUB_ENV when present.
set -euo pipefail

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

# Reuse an already booted or booting iPhone if one exists.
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

echo "[ios-sim-preboot] Starting background boot for simulator $udid"
nohup xcrun simctl boot "$udid" >/dev/null 2>&1 </dev/null &
disown || true

if [[ -n "${GITHUB_ENV:-}" ]]; then
  echo "SIM_UDID=$udid" >> "$GITHUB_ENV"
fi
echo "$udid"
