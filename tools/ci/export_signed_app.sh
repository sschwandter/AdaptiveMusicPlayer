#!/bin/bash
set -euo pipefail

TEMP_DIR="${RUNNER_TEMP:-/tmp}"
EXPORT_OPTIONS_PATH="$TEMP_DIR/ExportOptions.plist"

cleanup() {
  rm -f "$EXPORT_OPTIONS_PATH"
}
trap cleanup EXIT

cat > "$EXPORT_OPTIONS_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>developer-id</string>
  <key>signingCertificate</key>
  <string>$CODE_SIGN_IDENTITY</string>
  <key>signingStyle</key>
  <string>manual</string>
  <key>teamID</key>
  <string>$DEVELOPMENT_TEAM</string>
</dict>
</plist>
EOF

xcodebuild \
  -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportOptionsPlist "$EXPORT_OPTIONS_PATH" \
  -exportPath "$EXPORT_PATH"
