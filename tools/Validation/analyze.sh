#!/usr/bin/env bash
# Strict type-check of src/, games/ and examples/ with luau-lsp and the Roblox type definitions.
set -euo pipefail
cd "$(dirname "$0")/../.."
defs="tools/Validation/globalTypes.d.luau"
if [ ! -f "$defs" ]; then
	echo "Downloading Roblox type definitions..."
	curl -fsSL -o "$defs" https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/main/scripts/globalTypes.d.luau
fi
defs="$PWD/$defs"
# Sourcemap paths are relative to the project folder, so each one runs there.
check() { # <project folder> <source folder inside it>
	(cd "$1" && rojo sourcemap default.project.json -o sourcemap.json >/dev/null)
	local output
	output="$(cd "$1" && luau-lsp analyze --sourcemap sourcemap.json --definitions "@roblox=$defs" --platform roblox --no-flags-enabled "$2" 2>&1 \
		| grep -v -e '^\[INFO\]' -e 'didChangeWatchedFiles' || true)"
	if [ -n "$output" ]; then
		echo "$output"
		exit 1
	fi
	echo "luau-lsp analyze: no type errors in $1/$2"
}
check . src
check games/YangMemanggil server
check games/YangMemanggil client
check examples/EnvironmentalMemory server
check examples/UncannyMimic server
check examples/EmptyHouse server
check examples/TwoStories server
check examples/TwoStories client
