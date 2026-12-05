#!/usr/bin/env bash
# Copy the agent skill from the website, which is the master copy.
# Run before each release, then commit skills/feedback-duck/SKILL.md.
set -euo pipefail
cd "$(dirname "$0")/.."
src="${SKILL_SOURCE:-https://feedbackduck.eslamx.com/SKILL.md}"
dest="skills/feedback-duck/SKILL.md"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
curl --fail --location --silent --show-error --max-time 20 "$src" -o "$tmp"
head -n 3 "$tmp" | grep -q '^name: feedback-duck$' || { echo "sync-skill: unexpected content from $src" >&2; exit 1; }
mv "$tmp" "$dest"
echo "sync-skill: updated $dest from $src"
