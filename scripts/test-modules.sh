#!/bin/bash
# Unsigned checks for CI, optional explicit install on a paired iPhone.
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

build=.build/module-demo
mkdir -p "$build"
swift test --package-path examples/ModuleDemo/Mocks --scratch-path "$build/mocks"
swiftc -parse-as-library -DDEBUG -DNAP_DEVICE_QA sdk/ios/PilotDebug/{Modules,Observation}.swift \
    tests/ModuleTests.swift -o "$build/graph"
"$build/graph"
python3 tests/test_audit.py
common=(-quiet -project examples/ModuleDemo/ModuleDemo.xcodeproj -scheme ModuleDemo
        -destination 'generic/platform=iOS' -derivedDataPath "$build")
check_isolation() {
  local app="$build/Build/Products/$1-iphoneos/ModuleDemo.app"
  test -x "$app/ModuleDemo"
  if LC_ALL=C grep -aERq 'NAP_DEVICE_SESSION|NAP_MODULE_MODE|NAP_BENCH_MODE|NAPReadBenchmarkMemory|NAPIndexMetrics|NAPPilotModule|NAPPilotDebugSession|PilotDebugSession|modules\.list|modules\.trace|NAPPilotModuleEvent|runtime\.inspect|state\.snapshot|NAPDebugProperty|nap-port-' "$app"; then
    echo "Unexpected QA code in $1" >&2
    exit 1
  else
    test "$?" -eq 1
  fi
  echo "PASS ModuleDemo $1 isolation"
}
xcodebuild "${common[@]}" -configuration Release CODE_SIGNING_ALLOWED=NO \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) NAP_DEVICE_QA' \
    'GCC_PREPROCESSOR_DEFINITIONS=$(inherited) NAP_DEVICE_QA=1' build
check_isolation Release
xcodebuild "${common[@]}" -configuration Debug CODE_SIGNING_ALLOWED=NO build
check_isolation Debug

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
if $device; then
    xcrun devicectl device install app --device "$NAP_DEVICE" "$build/Build/Products/Debug-iphoneos/ModuleDemo.app"
    set -- --device "$NAP_DEVICE" --rounds "${NAP_ROUNDS:-1}"
    if [[ -n "${NAP_JUNIT:-}" ]]; then
        set -- "$@" --junit "$NAP_JUNIT"
    fi
    python3 -u tests/module_device.py "$@"
fi
