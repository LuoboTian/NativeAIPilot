#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cargo test --locked --manifest-path tools/nap/Cargo.toml
cargo build --locked --manifest-path tools/nap/Cargo.toml
build() {
  xcodebuild -quiet -project examples/AgentDemo/AgentDemo.xcodeproj -scheme AgentDemo \
    -destination 'generic/platform=iOS Simulator' -configuration "$1" -derivedDataPath .build/agent build
}
build Release
app=.build/agent/Build/Products/Release-iphonesimulator/AgentDemo.app
test -x "$app/AgentDemo"
if LC_ALL=C grep -aERq 'NAP_TICKET|NAP_PORT|PilotDebugSession|ui\.click|state\.read|state\.snapshot|state\.diff|runtime\.inspect|runtime\.read|NAPDebugProperty|PilotRuntimeObject|NAP_OBSERVE|NAP_STREAM|PilotDebug12DeviceStreamC|nap-port-|ui\.delta|ui\.watch|ui\.batch|agent\.run|NAP_SURFACE|NAPPilotSurface|ui\.screenshot|ui\.input|ui\.scroll|ui\.back|SYNTHETIC-SECRET|NAP_OBJC|NAPOCFixture|NAPPilotRuntimeObject|NAPPilotDebugSession|SampleCart|127\.0\.0\.1|No change' "$app"; then
  echo "Debug code found in Release" >&2
  exit 1
else
  test "$?" -eq 1
fi
build Debug
if [[ "${1:-}" != "--build-only" ]]; then
  python3 tests/agent.py
fi
