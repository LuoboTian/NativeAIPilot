#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PYTHONDONTWRITEBYTECODE=1
case "${1:---build-only}" in
  --build-only) device=false ;;
  --device)
    : "${NAP_DEVICE:?Set NAP_DEVICE to the paired iPhone identifier}"
    : "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your signing team}"
    device=true ;;
  *) echo "Usage: $0 [--build-only|--device]" >&2; exit 2 ;;
esac

python3 tests/test_assistant.py
./scripts/test-studio-services.sh
build=.build/assistant-checks
common=(-quiet -project examples/AssistantDemo/AssistantDemo.xcodeproj -scheme AssistantDemo
        -destination 'generic/platform=iOS' -derivedDataPath "$build")
inspect() {
  local app="$build/Build/Products/$1-iphoneos/AssistantDemo.app"
  test -x "$app/AssistantDemo"
  python3 - "$app/Metadata.appintents/extract.actionsdata" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    data = json.load(f)
action, = data["actions"].values()
shortcut, = data["autoShortcuts"]
assert action["identifier"] == shortcut["actionIdentifier"] == "StudioHoursIntent"
assert action["isDiscoverable"] and not action["parameters"] and shortcut["phraseTemplates"]
# Xcode 26 encodes requiresLocalDeviceAuthentication as 2.
assert action["isAuthPolExplicit"] and action["authenticationPolicy"] == 2
PY
  if [[ "$2" == QA ]]; then
    LC_ALL=C grep -aRq NAP_STUDIO_PROBE "$app"
  elif LC_ALL=C grep -aERq 'NAP_STUDIO_(MODE|PROBE|RUN)|studio-proof-|NAP_DEVICE_SESSION|PilotDebugSession|runtime\.inspect|nap-port-' "$app"; then
    echo "Unexpected QA code in $1" >&2
    exit 1
  else
    test "$?" -eq 1
  fi
  echo "PASS AssistantDemo $1 $2 App Intent metadata and isolation"
}
xcodebuild "${common[@]}" -configuration Release CODE_SIGNING_ALLOWED=NO \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) NAP_DEVICE_QA' \
    'GCC_PREPROCESSOR_DEFINITIONS=$(inherited) NAP_DEVICE_QA=1' build
inspect Release normal
xcodebuild "${common[@]}" -configuration Debug CODE_SIGNING_ALLOWED=NO build
inspect Debug normal

sign=(CODE_SIGNING_ALLOWED=NO)
if $device; then
    python3 -c 'from websockets.sync.client import connect'
    cargo build --locked --manifest-path tools/nap/Cargo.toml
    export NAP_TEST_BINARY="${CARGO_TARGET_DIR:-tools/nap/target}/debug/nap"
    sign=(CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_IDENTITY="Apple Development")
fi
xcodebuild "${common[@]}" -configuration Debug "${sign[@]}" \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEBUG NAP_DEVICE_QA' \
    'GCC_PREPROCESSOR_DEFINITIONS=$(inherited) DEBUG=1 NAP_DEVICE_QA=1' build
inspect Debug QA
if $device; then
    xcrun devicectl device install app --device "$NAP_DEVICE" "$build/Build/Products/Debug-iphoneos/AssistantDemo.app"
    set -- --device "$NAP_DEVICE"
    if [[ -n "${NAP_JUNIT:-}" ]]; then
        set -- "$@" --junit "$NAP_JUNIT"
    fi
    python3 -u tests/assistant_device.py "$@"
fi
