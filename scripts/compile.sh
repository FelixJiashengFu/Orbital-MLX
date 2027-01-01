#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
flags=(-parse-as-library -target arm64-apple-macosx15.0 -swift-version 5)
case "${1:-}" in
  check)
    # A fresh checkout must not need or create ../build or a partial .app.
    swiftc "${flags[@]}" -typecheck mac/*.swift
    swiftc "${flags[@]}" -DQA -typecheck mac/*.swift
    exit 0 ;;
  qa) flags+=(-DQA) ;;
  "") ;;
  *) echo "Usage: bash scripts/compile.sh [check|qa]" >&2; exit 2 ;;
esac

if [[ ! -x "../build/Orbital MLX.app/Contents/Resources/runtime/bin/python3.12" ]]; then
  echo "缺少内置运行时，请先执行 bash scripts/build.sh。" >&2
  exit 1
fi
build="$(cd ../build && pwd -P)"
app="$build/Orbital MLX.app"
resources="$app/Contents/Resources"
swiftc "${flags[@]}" -module-cache-path "$build/SwiftModules" -o "$build/OrbitalMLX" mac/*.swift
mkdir -p "$app/Contents/MacOS" "$resources/engine"
cp "$build/OrbitalMLX" "$app/Contents/MacOS/"
cp mac/Info.plist "$app/Contents/"
cp engine/*.py engine/catalog.json "$resources/engine/"
if [[ -e "$build/AppIcon.icns" ]]; then cp "$build/AppIcon.icns" "$resources/"; fi
if [[ "${1:-}" == qa ]]; then
  touch "$resources/QA-build"
else
  rm -f -- "$resources/QA-build"
fi
codesign -f -s - --timestamp=none "$app"
