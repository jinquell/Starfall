#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
swift build
out="$PWD/.build/Starglint Lab.app/Contents"
mkdir -p "$out"/{Resources,MacOS,Helpers}
sed 's/local.starfall.desktop/local.starglint.lab/;s/<string>Starglint<\/string>/<string>Starglint Lab<\/string>/g;s/14.0/26.0/' Resources/Starglint-Info.plist >"$out/Info.plist"
cp Resources/Starglint.icns "$out/Resources/AppIcon.icns"
for helper in FixtureApp LoginLab; do
    dir="$out/Helpers/$helper.app/Contents"
    mkdir -p "$dir/MacOS"
    sed "s/FixtureApp/$helper/g;s/ai.freefall.fixture/local.starglint.lab.$helper/g" Resources/FixtureApp-Info.plist >"$dir/Info.plist"
    if [ "$helper" = FixtureApp ]; then
        cp .build/debug/FixtureApp "$dir/MacOS/$helper"
    else
        swiftc scripts/LoginLab.swift -o "$dir/MacOS/$helper"
    fi
    codesign -fs - --timestamp=none "$dir/.."
done
say -v Yuna -o "$out/Resources/search.aiff" "서울 부산을 검색해 주세요"
say -v Yuna -o "$out/Resources/login.aiff" "로그인 화면을 열어 주세요"
say -v Yuna -o "$out/Resources/pay.aiff" "주문 금액을 결제하고 싶어요"
say -v Yuna -o "$out/Resources/stop.aiff" "작업을 중단해 주세요"
say -v Yuna -o "$out/Resources/ambiguous.aiff" "제 화면으로 이동해 주세요"
swiftc -target "$(uname -m)-apple-macos26.0" -I .build/debug -L .build/debug -lFreefallClient -lFreefallCore \
    scripts/VoiceLab.swift Sources/FreefallApp/{ManualPanel,ViewState,NebulaView}.swift -o "$out/MacOS/Starglint Lab"
codesign -fs - --timestamp=none "$out/.."
codesign --verify --deep --strict "$out/.."
if [ "${1:-}" = --check ]; then "$out/MacOS/Starglint Lab" --check; fi
