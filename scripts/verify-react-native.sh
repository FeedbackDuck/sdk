#!/usr/bin/env bash
# Verify the React Native wrapper, then build the example app for each platform.
# Flags: SKIP_ANDROID_BUILD=true and SKIP_IOS_BUILD=true skip one example build
# (used in CI, where each platform gets its own runner). RN_ARCHITECTURES
# passes -PreactNativeArchitectures to Gradle (for example x86_64).
# RN_VARIANT=release builds the release APK for device smoke (default debug).
# RN_IOS_CONFIGURATION (default Debug) and RN_IOS_DERIVED_DATA_PATH set the
# xcodebuild configuration and the output directory.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT_DIR="$(pwd)"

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
    sys.stderr.write(f"\n[verify-react-native] ERROR: Command timed out after {timeout_sec}s: {' '.join(cmd)}\n")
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

echo "[verify-react-native] 1/7 Checking vendored native source sync..."
./scripts/sync-react-native.sh --check

echo "[verify-react-native] 2/7 Installing package dependencies..."
(
  cd "$ROOT_DIR/react-native"
  run_with_timeout 300 npm install --no-audit --no-fund
)

echo "[verify-react-native] 3/7 Building TypeScript, typechecking, linting, and testing..."
(
  cd "$ROOT_DIR/react-native"
  npm run prepare
  npm run typecheck
  npm run lint
  CI=1 npx jest
)

echo "[verify-react-native] 4/7 Verifying npm pack contents..."
(
  cd "$ROOT_DIR/react-native"
  PACK_OUTPUT="$(npm pack --dry-run 2>&1)"
  echo "$PACK_OUTPUT"
  python3 - "$PACK_OUTPUT" <<'PY'
import sys

output = sys.argv[1]
required = [
    "build/index.js",
    "build/index.d.ts",
    "plugin/build/index.js",
    "app.plugin.js",
    "expo-module.config.json",
    "ios/FeedbackDuckReactNative.podspec",
    "ios/FeedbackDuckModule.swift",
    "ios/Vendor/FeedbackDuck/Core/FeedbackDuckBundle.swift",
    "ios/Vendor/FeedbackDuck/FeedbackDuck.swift",
    "ios/Vendor/FeedbackDuck/Resources/Localizable.xcstrings",
    "ios/Vendor/FeedbackDuck/Core/FeedbackDuckVideoRecorder.swift",
    "ios/Vendor/FeedbackDuck/Core/FeedbackDuckVideoAssetWriter.swift",
    "ios/Vendor/FeedbackDuck/UI/FeedbackDuckVideoSession.swift",
    "android/build.gradle",
    "android/src/main/java/com/eslamx/feedbackduck/reactnative/FeedbackDuckModule.kt",
    "android/src/vendor/kotlin/com/eslamx/feedbackduck/FeedbackDuck.kt",
    "android/src/vendor/kotlin/com/eslamx/feedbackduck/FeedbackDuckSurfaceCompositor.kt",
    "android/src/vendor/kotlin/com/eslamx/feedbackduck/FeedbackDuckScreenVideoSession.kt",
    "android/src/vendor/kotlin/com/eslamx/feedbackduck/FeedbackDuckScreenVideoEncoder.kt",
    "README.md",
    "CHANGELOG.md",
    "LICENSE",
]
forbidden = [
    "example/",
    "__tests__/",
    "node_modules/",
    "android/build/",
]
missing = [path for path in required if path not in output]
leaked = [path for path in forbidden if path in output]
if missing:
    print(f"[verify-react-native] ERROR: Missing files in npm pack: {missing}", file=sys.stderr)
    sys.exit(1)
if leaked:
    print(f"[verify-react-native] ERROR: Forbidden files in npm pack: {leaked}", file=sys.stderr)
    sys.exit(1)
print("[verify-react-native] npm pack whitelist check passed.")
PY
)

echo "[verify-react-native] 5/7 Installing example dependencies and running expo prebuild..."
(
  cd "$ROOT_DIR/react-native/example"
  run_with_timeout 300 npm install --no-audit --no-fund
  ./node_modules/.bin/tsc --noEmit
  if [[ "${SKIP_IOS_BUILD:-false}" == "true" ]]; then
    CI=1 run_with_timeout 600 npx expo prebuild --clean --platform android
  elif [[ "${SKIP_ANDROID_BUILD:-false}" == "true" ]]; then
    CI=1 run_with_timeout 600 npx expo prebuild --clean --platform ios
  else
    CI=1 run_with_timeout 600 npx expo prebuild --clean
  fi
  python3 - <<'PY'
import glob
import json
import os
import plistlib
from pathlib import Path

if os.environ.get("SKIP_IOS_BUILD", "false") == "true":
    print("[verify-react-native] SKIP_IOS_BUILD=true; checking Android prebuild output only.")
else:
    podfile_props = json.loads(Path("ios/Podfile.properties.json").read_text())
    assert podfile_props.get("ios.deploymentTarget") == "17.0", f"Unexpected ios.deploymentTarget: {podfile_props}"

    pbxproj_paths = glob.glob("ios/*.xcodeproj/project.pbxproj")
    assert pbxproj_paths, "Missing generated ios/*.xcodeproj/project.pbxproj"
    pbxproj = Path(pbxproj_paths[0]).read_text()
    assert "IPHONEOS_DEPLOYMENT_TARGET = 17.0;" in pbxproj, "Missing IPHONEOS_DEPLOYMENT_TARGET = 17.0 in project.pbxproj"

    plist_paths = glob.glob("ios/*/Info.plist")
    assert plist_paths, "Missing generated ios/*/Info.plist"
    with open(plist_paths[0], "rb") as fp:
        plist = plistlib.load(fp)
    assert plist.get("NSMicrophoneUsageDescription"), "Missing NSMicrophoneUsageDescription in Info.plist"
    assert plist.get("NSSpeechRecognitionUsageDescription"), "Missing NSSpeechRecognitionUsageDescription in Info.plist"

if os.environ.get("SKIP_ANDROID_BUILD", "false") == "true":
    print("[verify-react-native] SKIP_ANDROID_BUILD=true; checking iOS prebuild output only.")
else:
    gradle_props = Path("android/gradle.properties").read_text()
    assert "android.minSdkVersion=26" in gradle_props, "Missing android.minSdkVersion=26 in android/gradle.properties"

    manifest = Path("android/app/src/main/AndroidManifest.xml").read_text()
    assert "android.permission.RECORD_AUDIO" in manifest, "Missing RECORD_AUDIO permission in generated AndroidManifest.xml"

print("[verify-react-native] Config plugin prebuild assertions passed.")
PY
)

echo "[verify-react-native] 6/7 Building example Android APK..."
if [[ "${SKIP_ANDROID_BUILD:-false}" == "true" ]]; then
  echo "[verify-react-native] SKIP_ANDROID_BUILD=true; skipping Android example build"
else
  (
    cd "$ROOT_DIR/react-native/example/android"
    GRADLE_TASK="assembleDebug"
    if [[ "${RN_VARIANT:-debug}" == "release" ]]; then
      GRADLE_TASK="assembleRelease"
      echo "[verify-react-native] RN_VARIANT=release; building the release APK for device smoke"
    fi
    if [[ -z "${ANDROID_HOME:-}" && ! -f local.properties && -d "$HOME/Library/Android/sdk" ]]; then
      export ANDROID_HOME="$HOME/Library/Android/sdk"
    fi
    GRADLE_ARGS=(--no-daemon)
    INIT_SCRIPT=""
    if [[ -n "${ANDROID_HOME:-}" && ! -f "${ANDROID_HOME}/ndk/27.1.12297006/source.properties" ]]; then
      FALLBACK_NDK_PROP="$(find "${ANDROID_HOME}/ndk" -maxdepth 2 -name source.properties 2>/dev/null | sort -r | head -n 1 || true)"
      if [[ -n "$FALLBACK_NDK_PROP" ]]; then
        FALLBACK_NDK="$(basename "$(dirname "$FALLBACK_NDK_PROP")")"
        INIT_SCRIPT="$(mktemp -t feedback-duck-ndk.XXXXXX.gradle)"
        trap 'rm -f "$INIT_SCRIPT"' EXIT
        cat > "$INIT_SCRIPT" <<EOF
gradle.beforeProject { proj ->
  if (proj == proj.rootProject) {
    proj.ext.ndkVersion = "${FALLBACK_NDK}"
  }
}
EOF
        echo "[verify-react-native] Using installed Android NDK ${FALLBACK_NDK}"
        GRADLE_ARGS+=(--init-script "$INIT_SCRIPT")
      fi
    fi
    AVAIL_MB="$(df -Pm . | awk 'NR==2 {print $4}')"
    if [[ -n "$AVAIL_MB" && "$AVAIL_MB" -lt 8192 ]]; then
      echo "[verify-react-native] Low disk (${AVAIL_MB} MB free); limiting Android verification ABI to arm64-v8a"
      GRADLE_ARGS+=("-PreactNativeArchitectures=arm64-v8a")
    fi
    if [[ -n "${RN_ARCHITECTURES:-}" ]]; then
      echo "[verify-react-native] RN_ARCHITECTURES=${RN_ARCHITECTURES}; limiting Android verification ABI"
      GRADLE_ARGS+=("-PreactNativeArchitectures=${RN_ARCHITECTURES}")
    fi
    run_with_timeout 900 ./gradlew "${GRADLE_ARGS[@]}" "$GRADLE_TASK"
  )
fi

echo "[verify-react-native] 7/7 Building example iOS simulator target (no simulator booted)..."
if [[ "${SKIP_IOS_BUILD:-false}" == "true" ]]; then
  echo "[verify-react-native] SKIP_IOS_BUILD=true; skipping iOS simulator build"
else
  (
    cd "$ROOT_DIR/react-native/example/ios"
    if [[ ! -d Pods ]]; then
      run_with_timeout 600 pod install
    fi
    WORKSPACE="$(ls -d *.xcworkspace | head -n 1)"
    if [[ -z "$WORKSPACE" ]]; then
      echo "[verify-react-native] ERROR: No .xcworkspace found in example/ios" >&2
      exit 1
    fi
    SCHEME="$(python3 - "$WORKSPACE" <<'PY'
import json
import subprocess
import sys

ws = sys.argv[1]
raw = subprocess.check_output(["xcodebuild", "-list", "-json", "-workspace", ws], text=True)
data = json.loads(raw)
schemes = data.get("workspace", {}).get("schemes", [])
preferred = [s for s in schemes if "feedbackduck" in s.lower() and "pods" not in s.lower()]
print(preferred[0] if preferred else schemes[0])
PY
)"
    echo "[verify-react-native] Building workspace=$WORKSPACE scheme=$SCHEME"
    IOS_CONFIGURATION="${RN_IOS_CONFIGURATION:-Debug}"
    IOS_ARCHS="${RN_IOS_ARCHS:-$(uname -m)}"
    IOS_ARGS=(-workspace "$WORKSPACE" -scheme "$SCHEME" -configuration "$IOS_CONFIGURATION" -sdk iphonesimulator -destination "generic/platform=iOS Simulator")
    if [[ -n "${RN_IOS_DERIVED_DATA_PATH:-}" ]]; then
      IOS_ARGS+=(-derivedDataPath "$RN_IOS_DERIVED_DATA_PATH")
    fi
    run_with_timeout "${RN_IOS_BUILD_TIMEOUT_SEC:-1200}" xcodebuild build \
      ${IOS_ARGS[@]+"${IOS_ARGS[@]}"} \
      ARCHS="$IOS_ARCHS" \
      ONLY_ACTIVE_ARCH=YES \
      CODE_SIGNING_ALLOWED=NO \
      -quiet
  )
fi

echo "[verify-react-native] OK"
