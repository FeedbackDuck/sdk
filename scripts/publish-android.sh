#!/usr/bin/env bash
# Publish the Android library to Maven Central through the Central Portal.
# Publishing is deferred until the owner enables it. Run only on a clean
# tagged commit (for example v1.0.0).
# Credentials come from the environment or ~/.gradle/gradle.properties, never from this repo:
#   mavenCentralUsername / mavenCentralPassword
#   signingInMemoryKey / signingInMemoryKeyId / signingInMemoryKeyPassword
# After this task, publish the deployment on the Central Portal website.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT/android"

fail() {
  echo "[publish-android] ERROR: $1" >&2
  exit 1
}

# Prefer JDK 21. Dokka (the javadoc jar) cannot parse the JDK 25 version string.
if [[ -z "${JAVA_HOME:-}" ]] && /usr/libexec/java_home -v 21 >/dev/null 2>&1; then
  export JAVA_HOME="$(/usr/libexec/java_home -v 21)"
fi

# 1. JDK 21.
JAVA_MAJOR="$(java -version 2>&1 | sed -nE 's/.*version "([0-9]+).*/\1/p' | head -1)"
if [[ "${JAVA_MAJOR:-}" != "21" ]]; then
  fail "JDK 21 is required (found ${JAVA_MAJOR:-unknown}). Set JAVA_HOME to a JDK 21."
fi

# 2. Central credentials and signing key. Check names only. Never print values.
has_prop() {
  local name="$1"
  local env_name="ORG_GRADLE_PROJECT_${name}"
  [[ -n "${!env_name:-}" ]] && return 0
  [[ -f "$HOME/.gradle/gradle.properties" ]] &&
    grep -qE "^[[:space:]]*${name}=" "$HOME/.gradle/gradle.properties" && return 0
  return 1
}

has_prop mavenCentralUsername ||
  fail "mavenCentralUsername is missing (set ORG_GRADLE_PROJECT_mavenCentralUsername or add it to ~/.gradle/gradle.properties)."
has_prop mavenCentralPassword ||
  fail "mavenCentralPassword is missing (set ORG_GRADLE_PROJECT_mavenCentralPassword or add it to ~/.gradle/gradle.properties)."
has_prop signingInMemoryKey ||
  fail "signingInMemoryKey is missing (set ORG_GRADLE_PROJECT_signingInMemoryKey or add it to ~/.gradle/gradle.properties)."

# 3. Clean working tree.
if [[ -n "$(git -C "$REPO_ROOT" status --porcelain)" ]]; then
  fail "working tree is not clean. Commit or stash changes first."
fi

# 4. HEAD is exactly on a v* tag that matches the version in the build file.
TAG="$(git -C "$REPO_ROOT" describe --tags --exact-match HEAD 2>/dev/null || true)"
if [[ -z "$TAG" ]]; then
  fail "HEAD is not exactly on a tag. Tag a clean commit first."
fi
if [[ "$TAG" != v* ]]; then
  fail "HEAD tag $TAG does not start with 'v'."
fi
VERSION="$(sed -nE 's/^version = "([^"]+)"/\1/p' "$REPO_ROOT/android/sdk/build.gradle.kts" | head -1)"
if [[ "$TAG" != "v${VERSION}" ]]; then
  fail "HEAD tag $TAG does not match the build version $VERSION (expected v${VERSION})."
fi

if [[ -z "${ANDROID_HOME:-}" && ! -f local.properties && -d "$HOME/Library/Android/sdk" ]]; then
  export ANDROID_HOME="$HOME/Library/Android/sdk"
fi

exec ./gradlew --no-daemon ":sdk:publishToMavenCentral"
