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
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Werror -framework Foundation \
  -I sdk/ios/NAPCore/include -I sdk/ios/PilotNLU/include -I examples/ios -I "$build" \
  sdk/ios/NAPCore/NAPCore.m sdk/ios/PilotNLU/PilotNLU.m examples/ios/ShipmentService.m \
  tests/LanguageTests.m -o "$build/language"
"$build/language"
for suite in AssistantTests ChatTests; do
  xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Werror -framework Foundation \
    -I sdk/ios/NAPCore/include -I sdk/ios/PilotAI/include -I sdk/ios/PilotChat/include \
    -I sdk/ios/PilotNLU/include -I examples/ios -I "$build" \
    sdk/ios/NAPCore/NAPCore.m sdk/ios/PilotAI/PilotAI.m sdk/ios/PilotNLU/PilotNLU.m \
    sdk/ios/PilotChat/PilotChat.m examples/ios/ShipmentService.m examples/ios/ShipmentAI.m \
    "tests/$suite.m" -o "$build/$suite"
  "$build/$suite"
done
swift build
swift run --package-path examples/PluginDemo PluginDemo
python3 tests/PluginTests.py "$build"
tests/PodGeneration.sh
# The speech implementation is iOS-only and excluded from the host build.
xcrun --sdk iphoneos clang -target arm64-apple-ios15.0 -isysroot "$(xcrun --sdk iphoneos --show-sdk-path)" \
  -fobjc-arc -fmodules -Wall -Werror -fsyntax-only -I sdk/ios/PilotSpeech/include sdk/ios/PilotSpeech/PilotSpeech.m
scripts/generate.sh "$build/swift" tests/SwiftShipment.swift SwiftShipment
for file in capabilities.json tools.json NAPGenerated.h NAPAITools.h NAPIntents.swift; do
  cmp "$build/$file" "$build/swift/$file"
done
for file in sdk/ios/NAPCore/NAPCore.m examples/ios/ShipmentService.m; do
  xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Werror -I sdk/ios/NAPCore/include \
    -I "$build" -c "$file" -o "$build/$(basename "$file").o"
done
xcrun swiftc -I "$build/swift" -I sdk/ios/NAPCore/include -import-objc-header examples/ios/IntentBridge.h \
  examples/ios/PilotIntentHost.swift "$build/swift/NAPIntents.swift" tests/SwiftShipment.swift \
  tests/AdapterTests.swift "$build"/*.o -o "$build/adapters"
"$build/adapters"
# The original JSON fixture remains a compatibility test, not a demo input.
cargo run --quiet --locked --manifest-path tools/nap-gen/Cargo.toml -- fixtures/shipment.json "$build/Local.h" --adapters
python3 - "$build" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
assert json.loads((root / 'tools.json').read_text()) == []
assert 'AppIntent' not in (root / 'NAPIntents.swift').read_text()
PY
sed 's/(NAPFields \*)input/(NSString *)input/' examples/ios/ShipmentService.h > "$build/Bad.h"
if scripts/generate.sh "$build/bad" "$build/Bad.h" ShipmentService 2>"$build/error"; then
  echo "Invalid method was accepted" >&2
  exit 1
fi
grep -q 'expected - (void)nap_name' "$build/error"
