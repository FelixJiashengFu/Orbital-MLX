#!/bin/bash
# Run scripts/build.sh first. No user configuration or weights are included.
set -euo pipefail
cd "$(dirname "$0")/.."
build="$(cd ../build && pwd -P)"
app="$build/Orbital MLX.app"
if [[ -e "$app/Contents/Resources/QA-build" ]]; then
  echo "当前为测试构建，请先用 bash scripts/compile.sh 恢复发行构建。" >&2
  exit 1
fi
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
dest="$build/Orbital-MLX-$version-arm64.dmg"
if [[ -e "$dest" ]]; then printf 'Output exists at %s\n' "$dest" >&2; exit 1; fi
codesign --verify --deep --strict "$app"
stage=$(mktemp -d "$build/package.XXXXXXXX")
# Only remove the scratch folder that was just created.
trap 'if [[ "$stage" = "$build"/package.* ]]; then rm -rf -- "$stage"; fi' EXIT
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
cp docs/快速上手.md "$stage/"
cp docs/请先读我.txt "$stage/"
hdiutil create -volname 'Orbital MLX' -srcfolder "$stage" -format UDZO -fs HFS+ -imagekey zlib-level=7 "$dest"
hdiutil verify "$dest"
shasum -a 256 "$dest"
