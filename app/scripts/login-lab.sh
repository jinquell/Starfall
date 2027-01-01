#!/bin/bash
# Opt in explicitly to public sites. Run in a foreground macOS GUI session.
set -eu
cd "$(dirname "$0")/.."
case "${1:-local}" in
    ticket|theme) choices="" ;;
    local) choices="" ;;
    korail) choices="카카오,Apple" ;;
    github) choices="Google,Apple,패스키" ;;
    *) exit 2 ;;
esac
swift test --filter browserLoginLab >/dev/null
root="$PWD/.build/starglint-lab"
bundle="$root/LoginLab.app/Contents"
mkdir -p "$bundle/MacOS"
sed 's/FixtureApp/LoginLab/g;s/ai.freefall.fixture/ai.starglint.loginlab/g' Resources/FixtureApp-Info.plist >"$bundle/Info.plist"
swiftc scripts/LoginLab.swift -o "$bundle/MacOS/LoginLab"
"$bundle/MacOS/LoginLab" "${1:-local}" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
sleep 6
kill -0 "$pid"
LAB_ROUTE="${1:-local}" LAB_PID="$pid" LAB_CHOICES="$choices" swift test --skip-build --filter browserLoginLab
