#!/bin/bash
# Build the SDK's real declarations for native checks and type-check both iOS adapters.
set -euo pipefail
cd "$(dirname "$0")/.."
build=.build/sdk-author
samples=examples/SDKAuthor
mkdir -p "$build/PilotDebug" "$build/ios/PilotDebug"
swiftc -parse-as-library -DDEBUG -DNAP_DEVICE_QA -enable-testing -module-name PilotDebug \
    -emit-module -emit-module-path "$build/PilotDebug.swiftmodule" \
    -emit-objc-header -emit-objc-header-path "$build/PilotDebug/PilotDebug-Swift.h" \
    -emit-object sdk/ios/PilotDebug/Modules.swift -o "$build/Modules.o"
xcrun --sdk macosx clang -DDEBUG=1 -DNAP_DEVICE_QA=1 -fobjc-arc -fmodules -Wall -Werror \
    -I "$build" -c "$samples/IndexMetrics.m" -o "$build/IndexMetrics.o"
swiftc -parse-as-library -DDEBUG -DNAP_DEVICE_QA -I "$build" -Xcc -DDEBUG=1 -Xcc -DNAP_DEVICE_QA=1 -import-objc-header tests/SDKAuthorBridge.h \
    "$samples/SearchMetrics.swift" tests/SDKAuthorTests.swift "$build/Modules.o" "$build/IndexMetrics.o" \
    -o "$build/templates"
"$build/templates" > "$build/templates.json"
swiftc -parse-as-library -I "$build" tools/nap/SDKCheck.swift "$build/Modules.o" -o "$build/nap-sdk-check"
"$build/nap-sdk-check" --baseline "$samples/baseline.json" "$build/templates.json"
"$build/templates" --contract > "$build/templates.contract.json"
"$build/nap-sdk-check" --contract --baseline "$samples/baseline.contract.json" "$build/templates.contract.json"
python3 tests/test_sdk_author.py

ios=(-target arm64-apple-ios15.0 -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -DDEBUG -DNAP_DEVICE_QA)
swiftc "${ios[@]}" -module-name PilotDebug -emit-module -emit-module-path "$build/ios/PilotDebug.swiftmodule" \
    -emit-objc-header-path "$build/ios/PilotDebug/PilotDebug-Swift.h" sdk/ios/PilotDebug/Modules.swift
swiftc "${ios[@]}" -I "$build/ios" -typecheck "$samples/SearchMetrics.swift"
xcrun --sdk iphoneos clang -target arm64-apple-ios15.0 -isysroot "$(xcrun --sdk iphoneos --show-sdk-path)" \
    -DDEBUG=1 -DNAP_DEVICE_QA=1 -fobjc-arc -fmodules -Wall -Werror -I "$build/ios" \
    -fsyntax-only "$samples/IndexMetrics.m"
echo "PASS Native Swift and Objective-C adapters, catalog and iPhoneOS type checks"
