#!/bin/bash
set -euo pipefail
# Input zero is the pod directory. Each other input names one public service.
root="${SCRIPT_INPUT_FILE_0:?Missing NativeAIPilot directory}"
out="${SCRIPT_OUTPUT_FILE_0:?Missing output header}"
if [[ "$SCRIPT_INPUT_FILE_COUNT" -lt 2 || "$out" != */NAPBindings.h ]]; then
    echo "error: NativeAIPilot requires service headers and a NAPBindings.h output" >&2
    exit 1
fi
work=$(mktemp -d "${TEMP_DIR:-$(dirname "$out")}/nap.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/NativeAIPilot"
cp "$root"/sdk/ios/NAPCore/include/*.h "$work/NativeAIPilot/"
printf '%s\n' 'module NativeAIPilot { header "NAPCore.h" export * }' > "$work/NativeAIPilot/module.modulemap"
sdk=${PLATFORM_NAME:-iphonesimulator}
case "$sdk" in
    iphoneos) target=arm64-apple-ios15.0 ;;
    iphonesimulator) target=arm64-apple-ios15.0-simulator ;;
    *) echo "error: Unsupported CocoaPods platform $sdk" >&2; exit 1 ;;
esac
asts=()
for ((i=1; i<SCRIPT_INPUT_FILE_COUNT; i++)); do
    key="SCRIPT_INPUT_FILE_$i"
    file="${!key}"
    name=$(basename "$file" .h)
    if [[ "$file" != *.h || ! "$name" =~ ^[A-Za-z][A-Za-z0-9_]*$ || -e "$work/$name.ast" ]]; then
        echo "error: Expected a unique service header named ClassName.h: $file" >&2
        exit 1
    fi
    /usr/bin/xcrun --sdk "$sdk" clang -x objective-c -target "$target" -fblocks -fobjc-arc \
        -isysroot "$(/usr/bin/xcrun --sdk "$sdk" --show-sdk-path)" -fsyntax-only -DNAP_EXTRACT \
        -fmodules -fmodules-cache-path="$work/modules" -I "$work" -I "$work/NativeAIPilot" \
        -Xclang -ast-dump -Xclang "-ast-dump-filter=$name" "$file" > "$work/$name.ast"
    asts+=("$work/$name.ast")
done
driver="$root/tools/swift-plugin"
/bin/bash "$driver/run.sh" "$driver/Generate.swift" "$work/NAPBindings.h" --objc "${asts[@]}"
# The target sandbox only permits the declared header in DerivedSources.
cat "$work/NAPBindings.h" > "$out"
