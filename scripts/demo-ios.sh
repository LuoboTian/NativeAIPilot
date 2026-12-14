#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
device=${1:-$(xcrun simctl list devices available -j | python3 -c '
import json,sys
phones=[d for k,v in json.load(sys.stdin)["devices"].items() if ".iOS-" in k for d in v if "iPhone" in d["name"]]
print(next((d["udid"] for d in phones if d["state"]=="Booted"), phones[-1]["udid"] if phones else ""))')}
if [[ -z "$device" ]]; then echo "Install an iPhone simulator runtime first." >&2; exit 1; fi
derived="$PWD/.build/demo"
xcodebuild -quiet -project examples/ios/PilotDemo.xcodeproj -scheme PilotDemo \
  -configuration Debug -destination "generic/platform=iOS Simulator" \
  -derivedDataPath "$derived" build
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$derived/Build/Products/Debug-iphonesimulator/PilotDemo.app"
open -a Simulator --args -CurrentDeviceUDID "$device"
xcrun simctl launch --terminate-running-process "$device" org.nativeaipilot.demo
