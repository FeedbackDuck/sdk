"""Run one Maestro flow with a hard timeout. Usage: maestro-run.py <flow> [udid]"""
import os
import signal
import subprocess
import sys

# Includes the cold Maestro driver start (about 75-135 s on macOS runners).
TIMEOUT_SEC = int(os.environ.get("MAESTRO_TIMEOUT_SEC", "180"))
flow = sys.argv[1]
command = ["maestro", "test"]
if len(sys.argv) > 2:
    command += ["--device", sys.argv[2]]
command += ["-e", f"APP_ID={os.environ['APP_ID']}", flow]
process = subprocess.Popen(command, start_new_session=True)
try:
    sys.exit(process.wait(timeout=TIMEOUT_SEC))
except subprocess.TimeoutExpired:
    sys.stderr.write(f"ERROR: Maestro timed out after {TIMEOUT_SEC}s: {' '.join(command)}\n")
    try:
        os.killpg(process.pid, signal.SIGTERM)
        process.wait(timeout=5)
    except Exception:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except Exception:
            pass
    sys.exit(124)
