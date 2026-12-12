#!/bin/bash
set -euo pipefail

SRCROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TARGET_BUILD_DIR="$(mktemp -d)"
export SRCROOT TARGET_BUILD_DIR
trap 'rm -rf "$TARGET_BUILD_DIR"' EXIT
export INFOPLIST_PATH=Info.plist
plist="$TARGET_BUILD_DIR/$INFOPLIST_PATH"

build() {
  plutil -create xml1 - > "$plist"
  /usr/libexec/PlistBuddy -c 'Add :CFBundleShortVersionString string 1.0' "$plist"
  /usr/libexec/PlistBuddy -c 'Add :CFBundleVersion string 42' "$plist"
  APP_GIT_TAG="$1" sh "$SRCROOT/tools/sync_git_tag_version.sh"
}

verify() {
  bash "$SRCROOT/tools/ci/verify_bundle_version.sh" "$1" "$plist"
}

expect_rejection() {
  if verify "$1" 2>/dev/null; then
    echo "Unexpected release verification success for $1" >&2
    exit 1
  fi
}

for tag in AdaptiveMusicPlayer-v0.9.0 v0.9.0 refs/tags/AdaptiveMusicPlayer-v0.9.0; do
  build "$tag"
  verify "$tag"
done

for key in CFBundleShortVersionString CFBundleVersion AdaptiveGitTag; do
  build v0.9.0
  /usr/libexec/PlistBuddy -c "Set :$key 1.0" "$plist"
  expect_rejection v0.9.0
done

dev=AdaptiveMusicPlayer-v0.9.0-12-gabcdef-dirty
build "$dev"
[[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist") == 0.9.0 ]]
expect_rejection "$dev"

for tag in 123abcd v0.9.0junk AdaptiveMusicPlayer-v0.9.0.4; do
  build "$tag"
  [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist") == 1.0 ]]
  [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist") == 42 ]]
  expect_rejection "$tag"
done
