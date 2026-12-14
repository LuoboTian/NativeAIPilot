#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cargo test --locked --manifest-path tools/nap-gen/Cargo.toml
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
scripts/generate.sh "$build"
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Werror -framework Foundation \
  -I sdk/ios/NAPCore/include -I examples/ios -I "$build" sdk/ios/NAPCore/NAPCore.m \
  examples/ios/ShipmentService.m tests/CoreTests.m -o "$build/tests"
"$build/tests"
swift build
