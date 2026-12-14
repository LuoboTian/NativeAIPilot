#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"
mkdir -p "$1"
cargo run --quiet --locked --manifest-path tools/nap-gen/Cargo.toml -- fixtures/shipment.json "$1/NAPGenerated.h"
