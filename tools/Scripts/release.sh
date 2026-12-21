#!/usr/bin/env bash
# Builds the release package from the committed source tree (does NOT touch
# Roblox Studio).
#   tools/Scripts/release.sh [--allow-dirty]
# Output in build/release/:
#   HorrorKit-<version>.zip    source, docs, tests, tools, place file, models, manifest, check log
#   manifest.json              versions, file hashes, modules, dependencies, test status
#   check-log.txt              full output of tools/Scripts/check.sh
set -euo pipefail
cd "$(dirname "$0")/../.."

if [[ "${1:-}" != "--allow-dirty" ]] && [[ -n "$(git status --porcelain)" ]]; then
	echo "Working tree has uncommitted changes; commit first (or pass --allow-dirty)." >&2
	exit 1
fi

version="$(sed -n 's/^Constants.FRAMEWORK_VERSION = "\(.*\)"$/\1/p' src/shared/Constants/Constants.luau)"
[[ -n "$version" ]] || { echo "Could not read FRAMEWORK_VERSION" >&2; exit 1; }
out="build/release"
name="HorrorKit-$version"
rm -rf "$out"
mkdir -p "$out/$name/build" "$out/$name/models" "$out/tmp"

echo "== Checks (format, lint, types, tests, build)"
tools/Scripts/check.sh 2>&1 | tee "$out/check-log.txt"

echo "== Manifest"
lune run tools/Scripts/manifest.luau "$out/check-log.txt" "$out/manifest.json"

echo "== Place file and models"
rojo build default.project.json -o "$out/$name/build/HorrorKit.rbxl"
for pair in "HorrorKit:src/shared" "HorrorKitServer:src/server" "HorrorKitClient:src/client"; do
	model="${pair%%:*}"
	path="${pair#*:}"
	printf '{ "name": "%s", "tree": { "$path": "../../../%s" } }\n' "$model" "$path" > "$out/tmp/$model.project.json"
	rojo build "$out/tmp/$model.project.json" -o "$out/$name/models/$model.rbxm"
done

echo "== Package"
git archive HEAD | tar -x -C "$out/$name"
cp "$out/manifest.json" "$out/check-log.txt" "$out/$name/"
rm -rf "$out/tmp"
(cd "$out" && zip -qr "$name.zip" "$name")
echo "Release package: $out/$name.zip"
