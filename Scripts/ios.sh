#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$1" == boot ]]; then
    sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
    platform=$(xcrun --sdk iphonesimulator --show-sdk-platform-path)
    flags=(-swift-version 5 -sdk "$sdk" -target "$(uname -m)-apple-ios26.0-simulator" -F "$platform/Developer/Library/Frameworks")
    xcrun swiftc "${flags[@]}" -enable-testing -emit-module -module-name Inkfinity Inkfinity/*.swift -emit-module-path /tmp/Inkfinity.swiftmodule
    xcrun swiftc "${flags[@]}" -I /tmp -typecheck Tests/*.swift
    echo "Code and tests type checked"
fi
simulator_device() {
    xcrun simctl list devices available -j | python3 -c '
import json,sys
items=json.load(sys.stdin)["devices"]
for k in sorted(items,reverse=True):
    if ".iOS-" not in k or int(k.split(".iOS-")[1].split("-")[0])<26: continue
    for d in items[k]:
        if d["name"].startswith("iPhone"):
            print(d["udid"]); sys.exit(0)
sys.exit("An iOS 26+ simulator is required for tests.")'
}
if [[ "${1:-all}" == boot ]]; then
    # Overlap the cold simulator boot on a fresh CI runner with the device build.
    xcrun simctl boot "$(simulator_device)"
    exit 0
fi
xcodegen generate
mkdir -p work outputs
sdk=$(xcrun --sdk iphoneos --show-sdk-version | cut -d. -f1)
if (( sdk < 26 )); then echo 'Select Xcode 26 or newer.' >&2; exit 1; fi
if [[ "${1:-all}" != test ]]; then
xcodebuild -project Inkfinity.xcodeproj -scheme Inkfinity -destination 'generic/platform=iOS' \
  -configuration Release -derivedDataPath work/DerivedData CODE_SIGNING_ALLOWED=NO build
stage=$(mktemp -d "$PWD/work/unsigned.XXXXXX")
mkdir "$stage/Payload"
ditto work/DerivedData/Build/Products/Release-iphoneos/Inkfinity.app "$stage/Payload/Inkfinity.app"
ditto -c -k --keepParent "$stage/Payload" outputs/Inkfinity-unsigned.ipa
unzip -tq outputs/Inkfinity-unsigned.ipa

fi
if [[ "${1:-all}" != build ]]; then
device=$(simulator_device)
xcodebuild -project Inkfinity.xcodeproj -scheme Inkfinity -destination "id=$device" \
  -derivedDataPath work/DerivedData -parallel-testing-enabled NO test
fi
