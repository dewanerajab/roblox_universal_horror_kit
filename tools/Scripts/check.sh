#!/usr/bin/env bash
# Full local validation: format, lint, strict types, tests, place build.
set -euo pipefail
cd "$(dirname "$0")/../.."
echo "== StyLua (format check)"; stylua --check src tests && echo "ok"
echo "== Selene (lint)"; selene src tests
echo "== luau-lsp (strict types)"; tools/Validation/analyze.sh
echo "== Tests"; tools/Scripts/test.sh
echo "== Rojo build"; tools/Scripts/build.sh build/HorrorKit.rbxl
echo "All checks passed."
