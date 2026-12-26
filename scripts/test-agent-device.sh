#!/bin/bash
# Run only against the explicitly selected physical device. No simulator fallback.
set -euo pipefail
cd "$(dirname "$0")/.."
export PYTHONDONTWRITEBYTECODE=1
project=examples/AgentDemo/AgentDemo.xcodeproj
build=.build/agent-device
products="$build/Build/Products"
if [[ "${1:-}" != --release-only ]]; then
  : "${NAP_DEVICE:?Set NAP_DEVICE to a paired iPhone identifier}"
  : "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your Xcode development team}"
  python3 -c 'from websockets.sync.client import connect'
  cargo test --locked --manifest-path tools/nap/Cargo.toml
  cargo build --locked --manifest-path tools/nap/Cargo.toml
fi
common=(-quiet -project "$project" -scheme AgentDemo -destination 'generic/platform=iOS' -derivedDataPath "$build")
# Even with the QA opt-in, Release must compile out all observation code.
xcodebuild "${common[@]}" -configuration Release CODE_SIGNING_ALLOWED=NO \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) NAP_DEVICE_QA' \
  'GCC_PREPROCESSOR_DEFINITIONS=$(inherited) NAP_DEVICE_QA=1' build
app="$products/Release-iphoneos/AgentDemo.app"
test -x "$app/AgentDemo"
# Unstripped binaries can include DeviceStream.swift and .o paths even when
# the entire file is compiled out. Check the class symbol and socket imports.
imports=$(nm -u "$app/AgentDemo")
if grep -Eq '_(socket|bind|listen|accept)$' <<<"$imports"; then
  echo "Unexpected socket APIs in device Release" >&2
  exit 1
fi
if LC_ALL=C grep -aERq 'NAP_DEVICE_SESSION|modules\.list|modules\.trace|NAPPilotModuleEvent|NAPPilotModule|NAP_TICKET|NAP_PORT|PilotDebugSession|ui\.click|state\.read|state\.snapshot|state\.diff|runtime\.inspect|runtime\.read|NAPDebugProperty|PilotRuntimeObject|NAP_OBSERVE|NAP_STREAM|PilotDebug12DeviceStreamC|nap-port-|ui\.delta|ui\.watch|ui\.batch|agent\.run|NAP_SURFACE|NAPPilotSurface|ui\.screenshot|ui\.input|ui\.scroll|ui\.back|SYNTHETIC-SECRET|NAP_OBJC|NAPOCFixture|NAPPilotRuntimeObject|NAPPilotDebugSession|SampleCart|127\.0\.0\.1|No change' "$app"; then
  echo "Debug code found in device Release" >&2
  exit 1
else
  test "$?" -eq 1
fi
echo "PASS device Release isolation"
if [[ "${1:-}" == --release-only ]]; then exit 0; fi
xcodebuild "${common[@]}" -configuration Debug CODE_SIGN_STYLE=Automatic \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_IDENTITY="Apple Development" \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEBUG NAP_DEVICE_QA' \
  'GCC_PREPROCESSOR_DEFINITIONS=$(inherited) DEBUG=1 NAP_DEVICE_QA=1' build
xcrun devicectl device install app --device "$NAP_DEVICE" "$products/Debug-iphoneos/AgentDemo.app"
python3 -u tests/agent_device.py --device "$NAP_DEVICE"
