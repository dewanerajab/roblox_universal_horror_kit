#!/usr/bin/env bash
# Runs the HorrorKit test suite outside Roblox Studio.
# Usage: tools/Scripts/test.sh [filter] [--verbose]
set -euo pipefail
cd "$(dirname "$0")/../.."
rojo sourcemap default.project.json -o sourcemap.json >/dev/null
rojo sourcemap games/YangMemanggil/default.project.json -o games/YangMemanggil/sourcemap.json >/dev/null
rojo sourcemap examples/EnvironmentalMemory/default.project.json -o examples/EnvironmentalMemory/sourcemap.json >/dev/null
rojo sourcemap examples/UncannyMimic/default.project.json -o examples/UncannyMimic/sourcemap.json >/dev/null
rojo sourcemap examples/EmptyHouse/default.project.json -o examples/EmptyHouse/sourcemap.json >/dev/null
rojo sourcemap examples/TwoStories/default.project.json -o examples/TwoStories/sourcemap.json >/dev/null
lune run tests/run.luau "$@"
