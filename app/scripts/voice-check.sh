#!/bin/bash
# Run from a local macOS GUI session. Microphone capture requires a button press.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product FreefallApp
dir="$PWD/.build/voice-check"
mkdir -p "$dir"
cp scripts/VoiceCheck.swift "$dir/main.swift"
sed '/^extension AppState/,$d' Sources/FreefallApp/AppState+Aside.swift >"$dir/Aside.swift"
sed 's/OtherAudio/OtherInput/g;s/var playing/var busy/g;s/kAudioProcessPropertyIsRunningOutput/kAudioProcessPropertyIsRunningInput/g' \
    Sources/FreefallApp/OtherAudio.swift >"$dir/Busy.swift"
swiftc -default-isolation MainActor -I .build/debug .build/debug/Freefall{Client,Core}.o \
    Sources/FreefallApp/TurnDetector.swift "$dir"/{Aside,Busy,main}.swift -o "$dir/VoiceCheck"
if [ "${1:-}" != --build-only ]; then exec "$dir/VoiceCheck"; fi
