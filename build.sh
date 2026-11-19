#!/usr/bin/env bash
# Builds dist/wave-warp.aseprite-extension (a zip with package.json at its root)
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p dist
rm -f dist/wave-warp.aseprite-extension
(cd src && zip -q -X ../dist/wave-warp.aseprite-extension package.json plugin.lua core.lua)
echo "Built dist/wave-warp.aseprite-extension"
