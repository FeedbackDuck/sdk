#!/usr/bin/env bash
# Sync native iOS and Android SDK sources into the Flutter plugin.
# Usage: scripts/sync-flutter.sh [--check]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
IOS_SRC="$ROOT_DIR/Sources/FeedbackDuck"
IOS_DST="$ROOT_DIR/flutter/ios/feedback_duck/Sources/feedback_duck/Vendor"
ANDROID_SRC="$ROOT_DIR/android/sdk/src/main"
ANDROID_DST="$ROOT_DIR/flutter/android/src/vendor"

check_pair() {
  local src="$1"
  local dst="$2"
  local label="$3"
  if [[ ! -d "$dst" ]]; then
    echo "[sync-flutter] ERROR: missing $label directory ($dst). Run ./scripts/sync-flutter.sh" >&2
    return 1
  fi
  local diff_out
  if ! diff_out="$(diff -rq -x '.DS_Store' "$src" "$dst")"; then
    echo "[sync-flutter] ERROR: $label vendored files drifted from native source:" >&2
    echo "$diff_out" >&2
    echo "[sync-flutter] Run ./scripts/sync-flutter.sh to re-sync." >&2
    return 1
  fi
}

sync_pair() {
  local src="$1"
  local dst="$2"
  local label="$3"
  mkdir -p "$dst"
  rsync -a --delete --exclude='.DS_Store' "$src/" "$dst/"
  echo "[sync-flutter] synced $label -> ${dst#"$ROOT_DIR"/}"
}

if [[ "${1:-}" == "--check" ]]; then
  status=0
  check_pair "$IOS_SRC" "$IOS_DST" "iOS" || status=1
  check_pair "$ANDROID_SRC" "$ANDROID_DST" "Android" || status=1
  if [[ "$status" -ne 0 ]]; then
    exit "$status"
  fi
  echo "[sync-flutter] OK (no drift)"
elif [[ -z "${1:-}" ]]; then
  sync_pair "$IOS_SRC" "$IOS_DST" "iOS"
  sync_pair "$ANDROID_SRC" "$ANDROID_DST" "Android"
else
  echo "Usage: $0 [--check]" >&2
  exit 2
fi
