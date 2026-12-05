#!/usr/bin/env bash
# Copy a tagged SDK snapshot into an app repo.
# Usage: scripts/vendor-into.sh <ios|android> <app-repo-path> <tag>
#   ios     -> <app>/Vendor/FeedbackDuck   (add .package(path: "Vendor/FeedbackDuck"))
#   android -> <app>/vendor/feedback-duck  (add includeBuild("vendor/feedback-duck") in settings.gradle.kts)
set -euo pipefail
platform="${1:?platform ios|android}"
app="${2:?app repo path}"
ref="${3:?tag, for example v0.1.0}"
sdk="$(cd "$(dirname "$0")/.." && pwd)"

git -C "$sdk" rev-parse --verify --quiet "$ref^{commit}" >/dev/null || { echo "Unknown ref: $ref" >&2; exit 1; }
sha="$(git -C "$sdk" rev-parse "$ref^{commit}")"

case "$platform" in
  ios)
    dest="$app/Vendor/FeedbackDuck"
    rm -rf "$dest" && mkdir -p "$dest"
    git -C "$sdk" archive "$ref" Package.swift Sources Tests contract | tar -x -C "$dest"
    ;;
  android)
    dest="$app/vendor/feedback-duck"
    rm -rf "$dest" && mkdir -p "$dest"
    git -C "$sdk" archive "$ref" android | tar -x -C "$dest" --strip-components=1
    rm -f "$dest/gradlew" "$dest/gradlew.bat"
    rm -rf "$dest/gradle/wrapper"
    ;;
  *) echo "platform must be ios or android" >&2; exit 1 ;;
esac

printf 'Feedback Duck SDK\nref: %s\ncommit: %s\nsource: FeedbackDuck/sdk\nDo not edit. Re-run scripts/vendor-into.sh in the SDK repo.\n' "$ref" "$sha" > "$dest/VENDORED.txt"
echo "Vendored $ref ($sha) into $dest"
