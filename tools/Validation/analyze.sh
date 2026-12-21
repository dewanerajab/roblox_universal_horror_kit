#!/usr/bin/env bash
# Strict type-check of src/ with luau-lsp and the Roblox type definitions.
set -euo pipefail
cd "$(dirname "$0")/../.."
defs="tools/Validation/globalTypes.d.luau"
if [ ! -f "$defs" ]; then
	echo "Downloading Roblox type definitions..."
	curl -fsSL -o "$defs" https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/main/scripts/globalTypes.d.luau
fi
rojo sourcemap default.project.json -o sourcemap.json >/dev/null
output="$(luau-lsp analyze --sourcemap sourcemap.json --definitions "@roblox=$defs" --platform roblox --no-flags-enabled src 2>&1 \
	| grep -v -e '^\[INFO\]' -e 'didChangeWatchedFiles' || true)"
if [ -n "$output" ]; then
	echo "$output"
	exit 1
fi
echo "luau-lsp analyze: no type errors in src/"
