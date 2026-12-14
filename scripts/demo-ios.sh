#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Online testing is explicit. Read a temporary token only after building.
endpoint=
format=chat
if [[ ${1:-} == --chat ]]; then
    if [[ $# -lt 3 || -z $3 ]]; then
        echo "Usage: $0 --chat deepseek|openai|claude|HTTPS_URL MODEL [SIMULATOR_UDID]" >&2
        exit 1
    fi
    case "$2" in
        deepseek) endpoint=https://api.deepseek.com/chat/completions ;;
        openai) endpoint=https://api.openai.com/v1/chat/completions ;;
        claude) endpoint=https://api.anthropic.com/v1/messages; format=messages ;;
        https://*) endpoint=$2 ;;
        *) echo "Unknown provider or invalid endpoint" >&2; exit 1 ;;
    esac
    model=$3
    shift 3
fi
unset SIMCTL_CHILD_NAP_CHAT_TOKEN SIMCTL_CHILD_NAP_CHAT_MODEL SIMCTL_CHILD_NAP_CHAT_ENDPOINT SIMCTL_CHILD_NAP_CHAT_FORMAT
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
if [[ -n $endpoint ]]; then
    set +x
    printf 'Destination: %s (%s)\n' "$endpoint" "$model"
    IFS= read -r -s -p "Temporary credential for this destination: " token
    printf '\n'
    [[ -n "$token" ]] || exit 1
    export SIMCTL_CHILD_NAP_CHAT_ENDPOINT="$endpoint" SIMCTL_CHILD_NAP_CHAT_MODEL="$model"
    export SIMCTL_CHILD_NAP_CHAT_FORMAT="$format" SIMCTL_CHILD_NAP_CHAT_TOKEN="$token"
fi
xcrun simctl launch --terminate-running-process "$device" org.nativeaipilot.demo
