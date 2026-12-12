#!/bin/bash
set -euo pipefail

tag=${1#refs/tags/}
plist=$2
# A published release must be an exact tag, never a development build.
if [[ ! $tag =~ ^(AdaptiveMusicPlayer-)?v?([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
  echo "Invalid release tag $tag" >&2
  exit 1
fi
expected=${BASH_REMATCH[2]}
for key in CFBundleShortVersionString CFBundleVersion AdaptiveGitTag; do
  if [[ $key == AdaptiveGitTag ]]; then expected=$tag; fi
  actual=$(/usr/libexec/PlistBuddy -c "Print :$key" "$plist")
  if [[ $actual != "$expected" ]]; then
    echo "$key is $actual, expected $expected for $tag" >&2
    exit 1
  fi
done
