#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
DERIVED_DATA_PATH="$(cd "$DERIVED_DATA_PATH" && pwd)"
export DERIVED_DATA_PATH
export GITHUB_REPOSITORY=sschwandter/AdaptiveMusicPlayer
export RELEASE_TAG=AdaptiveMusicPlayer-v1.2.3
export RELEASE_ZIP="AdaptiveMusicPlayer-$RELEASE_TAG-macOS.zip"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

# Exercise the built bundle and the real release tools without production secrets.
app=AdaptiveMusicPlayer.app
ditto "$DERIVED_DATA_PATH/Build/Products/Release/$app" "$app"
plist="$app/Contents/Info.plist"
services="$app/Contents/Frameworks/Sparkle.framework/Versions/Current/XPCServices"
test -d "$services/Installer.xpc"
test -d "$services/Downloader.xpc"
codesign -d --entitlements - "$app" > entitlements.txt
bundle_id=$(plutil -extract CFBundleIdentifier raw "$plist")
grep -Fq "$bundle_id-spks" entitlements.txt
grep -Fq "$bundle_id-spki" entitlements.txt
for key in SUEnableInstallerLauncherService SUEnableDownloaderService SURequireSignedFeed SUVerifyUpdateBeforeExtraction; do
  [[ $(plutil -extract "$key" raw "$plist") == true ]]
done
[[ $(plutil -extract SUFeedURL raw "$plist") == "https://github.com/$GITHUB_REPOSITORY/releases/latest/download/appcast.xml" ]]

export SPARKLE_PRIVATE_KEY
SPARKLE_PRIVATE_KEY=$(openssl rand -base64 32)
public_key=$(swift -e '
  import CryptoKit
  import Foundation
  let seed = Data(base64Encoded: ProcessInfo.processInfo.environment["SPARKLE_PRIVATE_KEY"]!)!
  print(try Curve25519.Signing.PrivateKey(rawRepresentation: seed).publicKey.rawRepresentation.base64EncodedString())
')
plutil -replace SUPublicEDKey -string "$public_key" "$plist"
SRCROOT="$root" TARGET_BUILD_DIR="$PWD" INFOPLIST_PATH="$plist" APP_GIT_TAG="$RELEASE_TAG" \
  sh "$root/tools/sync_git_tag_version.sh"
codesign --force --sign - "$app"
bash "$root/tools/ci/package_app.sh" "$app" "$RELEASE_ZIP"
bash "$root/tools/ci/generate_appcast.sh"
[[ $(xmllint --xpath 'string(/rss/channel/item/*[local-name()="version"])' appcast.xml) == 1.2.3 ]]
[[ $(xmllint --xpath 'string(/rss/channel/item/enclosure/@length)' appcast.xml) == $(stat -f %z "$RELEASE_ZIP") ]]

SPARKLE_PRIVATE_KEY=$(openssl rand -base64 32)
if bash "$root/tools/ci/generate_appcast.sh" > mismatch.log 2>&1; then
  echo "Unexpected signing success with a mismatched key" >&2
  exit 1
fi
echo "Rejected mismatched Sparkle key as expected."
