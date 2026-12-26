#!/bin/bash
# Build two matching synthetic test apps. No simulator or automatic device selection.
set -euo pipefail
cd "$(dirname "$0")/.."
export PYTHONDONTWRITEBYTECODE=1
case "${1:---build-only}" in
    --build-only) sign=(CODE_SIGNING_ALLOWED=NO) ;;
    --device)
        : "${NAP_DEVICE:?Select your paired CoreDevice identifier}"
        : "${DEVELOPMENT_TEAM:?Set the development signing team}"
        python3 -c 'from websockets.sync.client import connect'
        cargo build --manifest-path tools/nap/Cargo.toml --locked
        export NAP_TEST_BINARY="${CARGO_TARGET_DIR:-tools/nap/target}/debug/nap"
        sign=(CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_IDENTITY="Apple Development") ;;
    *) echo "Usage: $0 [--build-only|--device]" >&2; exit 2 ;;
esac

for variant in baseline qa; do
    build=".build/module-scale/$variant"
    swift_flags='$(inherited) DEBUG NAP_BENCHMARK'
    objc_flags='$(inherited) DEBUG=1 NAP_BENCHMARK=1'
    if [[ "$variant" = qa ]]; then
        swift_flags+=" NAP_DEVICE_QA"
        objc_flags+=" NAP_DEVICE_QA=1"
    fi
    xcodebuild -quiet -project examples/ModuleDemo/ModuleDemo.xcodeproj -scheme ModuleDemo \
      -configuration Debug -destination generic/platform=iOS -derivedDataPath "$build" \
      "${sign[@]}" "SWIFT_ACTIVE_COMPILATION_CONDITIONS=$swift_flags" \
      "GCC_PREPROCESSOR_DEFINITIONS=$objc_flags" build
    app="$build/Build/Products/Debug-iphoneos/ModuleDemo.app"
    if LC_ALL=C grep -aERq 'NAP_DEVICE_SESSION|NAPPilotModule|PilotDebugSession|modules\.list|modules\.trace|NAPPilotModuleEvent' "$app"; then
        [[ "$variant" = qa ]] || { echo 'Unexpected QA code in baseline' >&2; exit 1; }
    else
        [[ $? = 1 && "$variant" = baseline ]] || { echo 'Missing QA code' >&2; exit 1; }
    fi
done
if [[ "${1:-}" = --device ]]; then
    python3 -u tests/module_scale.py --device "$NAP_DEVICE" --runs "${NAP_RUNS:-3}" --samples "${NAP_SAMPLES:-40}"
fi
