#!/usr/bin/env bash
# Verify both SDK platforms. Each platform script owns its own timeouts.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 -c "import json; json.load(open('contract/vectors.json')); json.load(open('contract/feedback.v1.schema.json')); json.load(open('contract/feedback.v2.schema.json'))"
echo "[verify] contract JSON parses"

if [[ "${SKIP_IOS:-false}" != "true" ]]; then
  ./scripts/verify-ios.sh
fi
if [[ "${SKIP_ANDROID:-false}" != "true" ]]; then
  ./scripts/verify-android.sh
fi
echo "[verify] OK"
