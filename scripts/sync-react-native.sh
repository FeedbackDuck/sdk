#!/usr/bin/env bash
# Sync native iOS and Android SDK sources into react-native/ (or verify with --check).
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT_DIR="$(pwd)"

IOS_SRC="${ROOT_DIR}/Sources/FeedbackDuck"
IOS_DEST="${ROOT_DIR}/react-native/ios/Vendor/FeedbackDuck"

ANDROID_KT_SRC="${ROOT_DIR}/android/sdk/src/main/kotlin"
ANDROID_KT_DEST="${ROOT_DIR}/react-native/android/src/vendor/kotlin"

ANDROID_RES_SRC="${ROOT_DIR}/android/sdk/src/main/res"
ANDROID_RES_DEST="${ROOT_DIR}/react-native/android/src/vendor/res"

ANDROID_MANIFEST_SRC="${ROOT_DIR}/android/sdk/src/main/AndroidManifest.xml"
ANDROID_MANIFEST_RN="${ROOT_DIR}/react-native/android/src/main/AndroidManifest.xml"

LICENSE_SRC="${ROOT_DIR}/LICENSE"
LICENSE_DEST="${ROOT_DIR}/react-native/LICENSE"

copy_tree() {
  local src="$1"
  local dest="$2"
  rm -rf "$dest"
  mkdir -p "$dest"
  cp -R "${src}/." "$dest/"
  find "$dest" -name '.DS_Store' -delete
}

check_tree() {
  local label="$1"
  local src="$2"
  local dest="$3"
  local tmp_dir="$4"
  local expected="${tmp_dir}/${label}"

  if [[ ! -d "$dest" ]]; then
    echo "[sync-react-native] ERROR: missing vendored directory: ${dest}" >&2
    return 1
  fi

  copy_tree "$src" "$expected"
  if ! diff -rq -x '.DS_Store' "$expected" "$dest" >/dev/null 2>&1; then
    echo "[sync-react-native] ERROR: drift detected in ${label}. Run ./scripts/sync-react-native.sh" >&2
    diff -rq -x '.DS_Store' "$expected" "$dest" >&2 || true
    return 1
  fi
}

check_manifest() {
  if [[ ! -f "$ANDROID_MANIFEST_RN" ]]; then
    echo "[sync-react-native] ERROR: missing ${ANDROID_MANIFEST_RN}" >&2
    return 1
  fi
  for token in \
    "android.permission.INTERNET" \
    "android.speech.RecognitionService" \
    "com.eslamx.feedbackduck.FeedbackDuckActivity" \
    "orientation|screenSize|screenLayout|smallestScreenSize|keyboardHidden" \
    "@style/Theme.FeedbackDuck"; do
    if ! grep -q "$token" "$ANDROID_MANIFEST_RN"; then
      echo "[sync-react-native] ERROR: ${ANDROID_MANIFEST_RN} is missing required entry '${token}' from ${ANDROID_MANIFEST_SRC}" >&2
      return 1
    fi
  done
}

if [[ "${1:-}" == "--check" ]]; then
  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_DIR"' EXIT

  check_tree "ios" "$IOS_SRC" "$IOS_DEST" "$TMP_DIR"
  check_tree "android-kotlin" "$ANDROID_KT_SRC" "$ANDROID_KT_DEST" "$TMP_DIR"
  check_tree "android-res" "$ANDROID_RES_SRC" "$ANDROID_RES_DEST" "$TMP_DIR"

  if [[ ! -f "$LICENSE_DEST" ]] || ! cmp -s "$LICENSE_SRC" "$LICENSE_DEST"; then
    echo "[sync-react-native] ERROR: drift detected in react-native/LICENSE. Run ./scripts/sync-react-native.sh" >&2
    exit 1
  fi

  check_manifest
  echo "[sync-react-native] check OK"
  exit 0
fi

copy_tree "$IOS_SRC" "$IOS_DEST"
copy_tree "$ANDROID_KT_SRC" "$ANDROID_KT_DEST"
copy_tree "$ANDROID_RES_SRC" "$ANDROID_RES_DEST"
cp "$LICENSE_SRC" "$LICENSE_DEST"

echo "[sync-react-native] synced iOS, Android, and LICENSE into react-native/"
