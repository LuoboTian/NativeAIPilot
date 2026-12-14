#!/bin/bash
set -euo pipefail
# Parse with the host toolchain even when the destination is an iPhone.
unset IPHONEOS_DEPLOYMENT_TARGET MACOSX_DEPLOYMENT_TARGET SWIFT_EXEC
export SDKROOT="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
compiler="$(/usr/bin/xcrun --sdk macosx --find swiftc)"
host="$(dirname "$compiler")/../lib/swift/host"
work="$(dirname "$2")"
exec "$(dirname "$compiler")/swift" -module-cache-path "$work/ModuleCache" \
    -I "$host" -L "$host" -Xlinker -rpath -Xlinker "$host" "$@"
