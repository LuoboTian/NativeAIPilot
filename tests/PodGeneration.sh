#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/NativeAIPilot"
cp sdk/ios/NAPCore/include/*.h "$work/NativeAIPilot/"
cp examples/PodDemo/EchoService.h "$work/EchoService.h"
export SCRIPT_INPUT_FILE_0="$PWD" SCRIPT_INPUT_FILE_1="$work/EchoService.h"
export SCRIPT_INPUT_FILE_COUNT=2 SCRIPT_OUTPUT_FILE_0="$work/NAPBindings.h"
export TEMP_DIR="$work"
generate() { bash tools/swift-plugin/objc.sh; }

generate
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Werror -framework Foundation \
  -I "$work" -I sdk/ios/NAPCore/include sdk/ios/NAPCore/NAPCore.m \
  examples/PodDemo/EchoService.m tests/PodTests.m -o "$work/pod-tests"
"$work/pod-tests"

# A second explicit service can coexist, but no two IDs can flatten to one tool name.
export SCRIPT_INPUT_FILE_COUNT=3 SCRIPT_INPUT_FILE_2="$work/Other.h"
sed 's/EchoService/Other/g;s/demo\./other./g' "$work/EchoService.h" > "$work/Other.h"
generate
grep -q NAPInstallOther "$work/NAPBindings.h"
sed -i '' 's/other.echo/demo_echo/' "$work/Other.h"
if generate 2>"$work/error"; then exit 1; fi
grep -q 'colliding capability IDs' "$work/error"
export SCRIPT_INPUT_FILE_COUNT=2
sed -i '' 's/app,ai/app/' "$work/EchoService.h"
generate
grep -Fq '@"[]"' "$work/NAPBindings.h"
if grep -q 'NAPInstallOther' "$work/NAPBindings.h"; then exit 1; fi

sed -i '' 's/NAPFields \*/NSString */' "$work/EchoService.h"
if generate 2>"$work/error"; then exit 1; fi
grep -q 'expected - (void)nap_name' "$work/error"
echo 'Objective-C multi-service, removal and invalid declaration checks passed'
