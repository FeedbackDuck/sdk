#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ "${SKIP_LINT:-false}" != "true" ]]; then
  if command -v swiftformat >/dev/null 2>&1; then
    echo "[verify-ios] swiftformat Sources Tests --swift-version 6.0 --lint"
    swiftformat Sources Tests --swift-version 6.0 --lint
  fi

  if command -v swiftlint >/dev/null 2>&1; then
    echo "[verify-ios] swiftlint lint --strict"
    swiftlint lint --strict
  fi

  echo "[verify-ios] plutil -lint Sources/FeedbackDuck/Resources/PrivacyInfo.xcprivacy"
  plutil -lint Sources/FeedbackDuck/Resources/PrivacyInfo.xcprivacy
fi

BOOTED_BY_SCRIPT=""
LOCK_DIR=""
LOCK_HELD=0

run_with_timeout() {
  local timeout_sec="$1"
  shift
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
    sys.stderr.write(f"\n[verify-ios] ERROR: Command timed out after {timeout_sec}s: {' '.join(cmd)}\n")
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
}

acquire_device_lock() {
  local lock_root="${TMPDIR:-/tmp}"
  lock_root="${lock_root%/}"
  local lock_dir="${lock_root}/factory-device-ios.lock"
  local waited=0
  local timeout_sec="${DEVICE_LOCK_TIMEOUT_SEC:-300}"
  LOCK_DIR="$lock_dir"
  while ! mkdir "$lock_dir" 2>/dev/null; do
    if [[ -f "$lock_dir/pid" ]]; then
      local holder_pid=""
      holder_pid="$(cat "$lock_dir/pid" 2>/dev/null || true)"
      if [[ "$holder_pid" =~ ^[0-9]+$ ]] && ! kill -0 "$holder_pid" 2>/dev/null; then
        echo "[verify-ios] Removing stale device lock held by dead PID $holder_pid." >&2
        rm -rf "$lock_dir" 2>/dev/null || true
        continue
      fi
    fi
    if [[ "$waited" -ge "$timeout_sec" ]]; then
      echo "[verify-ios] ERROR: Timed out waiting ${timeout_sec}s for device lock ($lock_dir)." >&2
      return 1
    fi
    sleep 1
    waited=$((waited + 1))
  done
  printf '%s\n' "$$" > "$lock_dir/pid"
  LOCK_HELD=1
}

release_device_lock() {
  if [[ "${LOCK_HELD:-0}" == "1" && -n "${LOCK_DIR:-}" ]]; then
    rm -rf "$LOCK_DIR" 2>/dev/null || true
    LOCK_HELD=0
  fi
}

cleanup_sim() {
  local rc=$?
  local sim="${BOOTED_BY_SCRIPT:-}"
  BOOTED_BY_SCRIPT=""
  if [[ -n "$sim" ]]; then
    if [[ "${KEEP_DEVICE:-0}" == "1" ]]; then
      echo "[verify-ios] KEEP_DEVICE=1 set; leaving simulator $sim booted." >&2
    else
      echo "[verify-ios] Shutting down simulator $sim..." >&2
      xcrun simctl shutdown "$sim" >/dev/null 2>&1 || true
    fi
  fi
  release_device_lock
  exit "$rc"
}

trap cleanup_sim EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

ALLOW_PARALLEL="${DEVICE_ALLOW_PARALLEL:-0}"
if [[ "$ALLOW_PARALLEL" == "1" ]]; then
  echo "[verify-ios] WARNING: DEVICE_ALLOW_PARALLEL=1 set; ignoring already-booted simulators." >&2
fi

acquire_device_lock

SIM_INFO="$(python3 - "${SIM_ID:-}" "$ALLOW_PARALLEL" <<'PY'
import json
import re
import subprocess
import sys
import time

explicit_id = sys.argv[1]
allow_parallel = sys.argv[2] == "1"


def list_simctl():
    raw = subprocess.check_output(["xcrun", "simctl", "list", "-j", "runtimes", "devices"], text=True)
    return json.loads(raw)


def version_tuple(v: str):
    parts = []
    for p in v.split("."):
        m = re.match(r"(\d+)", p)
        parts.append(int(m.group(1)) if m else 0)
    return tuple(parts)


def iphone_rank(dev: dict):
    name = dev.get("name", "")
    m = re.search(r"iPhone\s+(\d+)", name)
    num = int(m.group(1)) if m else 0
    if "Pro" in name and "Max" not in name:
        tier = 4
    elif "Pro Max" in name:
        tier = 3
    elif m and name.strip() == f"iPhone {num}":
        tier = 2
    else:
        tier = 1
    return (num, tier, name)


def build_runtime_meta(data):
    runtime_meta = {}
    for rt in data.get("runtimes", []):
        if not rt.get("isAvailable"):
            continue
        name = rt.get("name", "")
        if not (rt.get("platform") == "iOS" or name.startswith("iOS ")):
            continue
        rt_id = rt.get("identifier", "")
        runtime_meta[rt_id] = (version_tuple(rt.get("version", "0")), name)
    return runtime_meta


if explicit_id:
    waited = 0
    while True:
        data = list_simctl()
        runtime_meta = build_runtime_meta(data)
        devices_map = data.get("devices", {})
        matched = None
        for rt_id, (ver, rt_name) in runtime_meta.items():
            for d in devices_map.get(rt_id, []):
                if d.get("udid") == explicit_id:
                    matched = (d, rt_name)
                    break
            if matched is not None:
                break
        if matched is None:
            print(f"{explicit_id}|{explicit_id}|explicit|Shutdown")
            sys.exit(0)
        d, rt_name = matched
        state = d.get("state", "Shutdown")
        if state in ("Creating", "Shutting Down") and waited < 30:
            time.sleep(1)
            waited += 1
            continue
        if state in ("Creating", "Shutting Down"):
            print(f"[verify-ios] ERROR: Explicit simulator {explicit_id} stayed in '{state}' state.", file=sys.stderr)
            sys.exit(1)
        state_out = state if state in ("Booted", "Booting") else "Shutdown"
        print(f"{d['udid']}|{d.get('name', explicit_id)}|{rt_name}|{state_out}")
        sys.exit(0)

waited = 0
while True:
    data = list_simctl()
    runtime_meta = build_runtime_meta(data)
    devices_map = data.get("devices", {})

    booted_candidates = []
    booting_candidates = []
    transitional_candidates = []
    ready_candidates = []
    total_candidates = 0

    for rt_id, (ver, rt_name) in runtime_meta.items():
        iphones = [
            d for d in devices_map.get(rt_id, [])
            if d.get("isAvailable") and d.get("name", "").startswith("iPhone")
        ]
        for d in iphones:
            total_candidates += 1
            state = d.get("state", "Shutdown")
            entry = (ver, iphone_rank(d), rt_name, d, state)
            if state == "Booted":
                booted_candidates.append(entry)
            elif state == "Booting":
                booting_candidates.append(entry)
            elif state in ("Creating", "Shutting Down"):
                transitional_candidates.append(entry)
            else:
                ready_candidates.append(entry)

    if total_candidates == 0:
        print("No available iOS simulator runtime with an iPhone device found.", file=sys.stderr)
        sys.exit(1)

    if not allow_parallel:
        if booted_candidates:
            booted_candidates.sort(key=lambda item: (item[0], item[1]), reverse=True)
            _, _, rt_name, chosen, state = booted_candidates[0]
            print(f"{chosen['udid']}|{chosen['name']}|{rt_name}|Booted")
            sys.exit(0)
        if booting_candidates:
            booting_candidates.sort(key=lambda item: (item[0], item[1]), reverse=True)
            _, _, rt_name, chosen, state = booting_candidates[0]
            print(f"{chosen['udid']}|{chosen['name']}|{rt_name}|Booting")
            sys.exit(0)
        if transitional_candidates and waited < 30:
            time.sleep(1)
            waited += 1
            continue
        if any(item[4] == "Creating" for item in transitional_candidates):
            print("[verify-ios] ERROR: An iPhone simulator is stuck in Creating state.", file=sys.stderr)
            sys.exit(1)

    if not ready_candidates:
        if waited < 30:
            time.sleep(1)
            waited += 1
            continue
        print("[verify-ios] ERROR: All iPhone simulators are in transitional states.", file=sys.stderr)
        sys.exit(1)

    ready_candidates.sort(key=lambda item: (item[0], item[1]), reverse=True)
    _, _, rt_name, chosen, state = ready_candidates[0]
    state_out = state if state in ("Booted", "Booting") else "Shutdown"
    print(f"{chosen['udid']}|{chosen['name']}|{rt_name}|{state_out}")
    sys.exit(0)
PY
)"

IFS='|' read -r SIM_UDID SIM_NAME SIM_RUNTIME SIM_STATE <<< "$SIM_INFO"
if [[ "$SIM_STATE" == "Booted" ]]; then
  echo "[verify-ios] Reusing booted simulator: $SIM_NAME ($SIM_RUNTIME, $SIM_UDID)"
elif [[ "$SIM_STATE" == "Booting" ]]; then
  echo "[verify-ios] Reusing booting simulator: $SIM_NAME ($SIM_RUNTIME, $SIM_UDID); waiting for boot..."
  run_with_timeout "${SIM_BOOT_TIMEOUT_SEC:-120}" xcrun simctl bootstatus "$SIM_UDID" -b >/dev/null
else
  echo "[verify-ios] Selected simulator: $SIM_NAME ($SIM_RUNTIME, $SIM_UDID)"
  BOOTED_BY_SCRIPT="$SIM_UDID"
  echo "[verify-ios] Booting simulator $SIM_UDID..."
  xcrun simctl boot "$SIM_UDID" >/dev/null 2>&1 || true
  run_with_timeout "${SIM_BOOT_TIMEOUT_SEC:-120}" xcrun simctl bootstatus "$SIM_UDID" -b >/dev/null
fi

release_device_lock

python3 - "$SIM_UDID" <<'PY'
import os
import signal
import subprocess
import sys

udid = sys.argv[1]
cmd = [
    "xcodebuild",
    "test",
    "-scheme",
    "FeedbackDuck",
    "-destination",
    f"platform=iOS Simulator,id={udid}",
]
print("[verify-ios] Running:", " ".join(cmd), flush=True)
proc = subprocess.Popen(cmd, start_new_session=True)
try:
    rc = proc.wait(timeout=900)
except subprocess.TimeoutExpired:
    print("[verify-ios] Timeout (900s) exceeded; killing process group.", file=sys.stderr, flush=True)
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    proc.wait()
    sys.exit(124)

sys.exit(rc)
PY

echo "[verify-ios] OK"
