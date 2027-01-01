#!/usr/bin/env bash
# Full local validation: format, lint, strict types, tests, place build.
set -euo pipefail
cd "$(dirname "$0")/../.."
echo "== StyLua (format check)"; stylua --check src tests games examples; echo "ok"
echo "== Selene (lint)"; selene src tests games examples
echo "== luau-lsp (strict types)"; tools/Validation/analyze.sh
echo "== Tests"; tools/Scripts/test.sh
echo "== Rojo build"; tools/Scripts/build.sh build/HorrorKit.rbxl
tools/Scripts/build.sh build/YangMemanggil.rbxl games/YangMemanggil/default.project.json
tools/Scripts/build.sh build/EnvironmentalMemoryDemo.rbxl examples/EnvironmentalMemory/default.project.json
tools/Scripts/build.sh build/UncannyMimicDemo.rbxl examples/UncannyMimic/default.project.json
tools/Scripts/build.sh build/EmptyHouseDemo.rbxl examples/EmptyHouse/default.project.json
tools/Scripts/build.sh build/TwoStoriesDemo.rbxl examples/TwoStories/default.project.json
echo "All checks passed."
