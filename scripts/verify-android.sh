#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Find the Android SDK when local.properties is absent (fresh clone or worktree).
if [[ -z "${ANDROID_HOME:-}" && ! -f android/local.properties && -d "$HOME/Library/Android/sdk" ]]; then
  export ANDROID_HOME="$HOME/Library/Android/sdk"
fi

python3 - <<'PY'
import os
import signal
import subprocess
import sys

TIMEOUT_SECONDS = 900

proc = subprocess.Popen(
    [
        "./gradlew",
        "--no-daemon",
        ":sdk:testDebugUnitTest",
        ":sdk:lintDebug",
        ":sdk:assembleRelease",
    ],
    cwd="android",
    start_new_session=True,
)
try:
    returncode = proc.wait(timeout=TIMEOUT_SECONDS)
except subprocess.TimeoutExpired:
    print(f"[verify-android] timed out after {TIMEOUT_SECONDS}s; killing process group", file=sys.stderr)
    os.killpg(proc.pid, signal.SIGKILL)
    proc.wait()
    sys.exit(124)

sys.exit(returncode)
PY
echo "[verify-android] OK"
