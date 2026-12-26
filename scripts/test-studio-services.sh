#!/bin/bash
# Run both offline implementations on macOS, then compile both for iPhoneOS.
set -euo pipefail
cd "$(dirname "$0")/.."
build=.build/108-services
sample=examples/AssistantDemo
mkdir -p "$build"
for library in NAPCore PilotAI; do
    mkdir -p "$build/$library"
    echo "module $library { umbrella \"$PWD/sdk/ios/$library/include\" export * }" > "$build/$library/module.modulemap"
done
clangflags=(-fobjc-arc -fblocks -fmodules -Wall -Werror -I "$build" -I sdk/ios/NAPCore/include -I sdk/ios/PilotAI/include)
swiftflags=(-parse-as-library -I "$build" -Xcc -Isdk/ios/NAPCore/include -import-objc-header "$sample/StudioOC.h")
for source in sdk/ios/NAPCore/NAPCore.m sdk/ios/PilotAI/PilotAI.m "$sample/StudioOC.m"; do
    xcrun --sdk macosx clang "${clangflags[@]}" -c "$source" -o "$build/$(basename "$source").o"
done
swiftc "${swiftflags[@]}" "$sample/StudioServices.swift" tests/StudioServicesTests.swift \
    "$build/NAPCore.m.o" "$build/PilotAI.m.o" "$build/StudioOC.m.o" -o "$build/services"
"$build/services"
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun --sdk iphoneos clang -target arm64-apple-ios15.0 -isysroot "$sdk" "${clangflags[@]}" \
    -c "$sample/StudioOC.m" -o "$build/StudioOC-ios.o"
swiftc -target arm64-apple-ios15.0 -sdk "$sdk" "${swiftflags[@]}" \
    -c "$sample/StudioServices.swift" -o "$build/StudioServices-ios.o"
echo "PASS Swift and Objective-C iPhoneOS arm64 compilation"
