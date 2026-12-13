#!/bin/bash
set -euo pipefail

: "${SPARKLE_PRIVATE_KEY:?Set the SPARKLE_PRIVATE_KEY Actions secret before releasing}"
bin="$DERIVED_DATA_PATH/SourcePackages/artifacts/sparkle/Sparkle/bin"
releases="https://github.com/$GITHUB_REPOSITORY/releases"
download="$releases/download/$RELEASE_TAG/"

# Only the final, stapled archive belongs in this release's feed.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$RELEASE_ZIP" "$work/"
feed="$work/appcast.xml"

printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$bin/generate_appcast" --ed-key-file - \
  --download-url-prefix "$download" \
  --full-release-notes-url "$releases/tag/$RELEASE_TAG" \
  "$work"

# A key mismatch can leave an unsigned enclosure even when the tool succeeds.
url=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' "$feed")
signature=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])' "$feed")
if [[ "$url" != "$download${RELEASE_ZIP##*/}" || -z "$signature" ]]; then
  echo "Missing Sparkle signature or incorrect download URL. Check SUPublicEDKey and SPARKLE_PRIVATE_KEY." >&2
  exit 1
fi
printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$bin/sign_update" --ed-key-file - --verify "$feed"
printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$bin/sign_update" --ed-key-file - --verify "$RELEASE_ZIP" "$signature"
cp "$feed" appcast.xml
