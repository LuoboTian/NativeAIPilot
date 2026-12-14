#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"
out=${1:?usage: generate.sh OUTPUT_DIR [SOURCE SERVICE]}
source_file=${2:-examples/ios/ShipmentService.h}
service=${3:-ShipmentService}
mkdir -p "$out"
stage=$(mktemp -d "$out/.nap.XXXXXX")
trap 'rm -rf "$stage"' EXIT
# Run extractors on the build host, even when invoked from an iOS build phase.
export SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
unset MACOSX_DEPLOYMENT_TARGET IPHONEOS_DEPLOYMENT_TARGET
case "$source_file" in
  *.h)
    xcrun --sdk macosx clang -x objective-c -fblocks -DNAP_EXTRACT -fsyntax-only \
      -I sdk/ios/NAPCore/include -Xclang -ast-dump -Xclang "-ast-dump-filter=$service" "$source_file" |
      python3 tools/extractors/objc.py "$service" > "$stage/declarations"
    ;;
  *.swift)
    host="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host"
    xcrun swiftc -I "$host" -L "$host" -Xlinker -rpath -Xlinker "$host" \
      tools/extractors/swift.swift -o "$stage/extract"
    "$stage/extract" "$source_file" "$service" > "$stage/declarations"
    ;;
  *) echo "Expected .h or .swift source" >&2; exit 1 ;;
esac
python3 tools/extractors/spec.py < "$stage/declarations" > "$stage/capabilities.json"
cargo run --quiet --locked --manifest-path tools/nap-gen/Cargo.toml -- \
  "$stage/capabilities.json" "$stage/NAPGenerated.h" --adapters
for file in NAPGenerated.h NAPAITools.h NAPIntents.swift tools.json capabilities.json; do
    cmp -s "$stage/$file" "$out/$file" || mv -f "$stage/$file" "$out/$file"
done
