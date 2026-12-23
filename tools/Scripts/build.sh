#!/usr/bin/env bash
# Builds a place file from the source tree (does NOT touch Roblox Studio).
# Usage: tools/Scripts/build.sh [output path, default build/HorrorKit.rbxl] [project file]
set -euo pipefail
cd "$(dirname "$0")/../.."
out="${1:-build/HorrorKit.rbxl}"
mkdir -p "$(dirname "$out")"
rojo build "${2:-default.project.json}" -o "$out"
