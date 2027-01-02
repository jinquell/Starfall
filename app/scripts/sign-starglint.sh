#!/bin/bash
# Use a pinned local signing certificate, never silently fall back to ad hoc.
set -euo pipefail
app="${1:?Pass a staged Starglint.app}"
identity="${2:?Pass the SHA-1 fingerprint of the Starglint development certificate}"
[[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]]
test "$(plutil -extract CFBundleName raw "$app/Contents/Info.plist")" = Starglint
id=local.starfall.desktop
plutil -replace CFBundleIdentifier -string "$id" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$(date -u +%Y%m%d%H%M%S)" "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "1.0.0" "$app/Contents/Info.plist"
codesign --force --options runtime --timestamp=none --entitlements "$(dirname "$0")/../Resources/Starglint.entitlements" --sign "$identity" "$app"
codesign --verify --deep --strict -R="identifier \"$id\" and certificate leaf = H\"$identity\"" "$app"
codesign -dr - "$app"
