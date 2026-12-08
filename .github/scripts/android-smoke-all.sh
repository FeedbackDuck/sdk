#!/usr/bin/env bash
# Run Android Maestro smoke flows sequentially on one already-booted KVM AVD.
# Usage: RUN_FLUTTER=true|false RUN_RN=true|false bash .github/scripts/android-smoke-all.sh
set -euo pipefail

ran=0
if [[ "${RUN_FLUTTER:-false}" == "true" ]]; then
  echo "[android-smoke-all] Running Flutter Android smoke flow..."
  bash .github/scripts/android-smoke.sh flutter
  ran=1
fi

if [[ "${RUN_RN:-false}" == "true" ]]; then
  echo "[android-smoke-all] Running React Native Android smoke flow..."
  bash .github/scripts/android-smoke.sh react-native
  ran=1
fi

if [[ "$ran" -eq 0 ]]; then
  echo "[android-smoke-all] No wrapper selected; nothing to run."
fi
