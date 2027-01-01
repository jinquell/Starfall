#!/bin/bash
# Keep rollback copies out of Launch Services. No installed files are modified.
set -euo pipefail
umask 077
src="$HOME/Applications/Starglint.app"
out="${1:?Pass a directory for Starglint zip backups}"
test "$(plutil -extract CFBundleIdentifier raw "$src/Contents/Info.plist")" = local.starfall.desktop
codesign --verify --deep --strict "$src"
mkdir -p "$out"
tmp=$(mktemp -d "$out/.verify.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
dest="$out/Starglint-$(date -u +%Y%m%dT%H%M%SZ).zip"
test ! -e "$dest"
ditto -c -k --sequesterRsrc --keepParent "$src" "$tmp/Starglint.zip"
ditto -x -k "$tmp/Starglint.zip" "$tmp/extract"
copy="$tmp/extract/Starglint.app"
codesign --verify --deep --strict "$copy"
cmp "$src/Contents/MacOS/Starglint" "$copy/Contents/MacOS/Starglint"
mv "$tmp/Starglint.zip" "$dest"
printf '%s\n' "$dest"
