#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
build="$(cd ../build && pwd -P)"
app="$build/Orbital MLX.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
if [ "${1:-}" = check ]; then mode=(-typecheck); else mode=(-o "$build/OrbitalMLX"); fi
flags=()
if [ "${1:-}" = qa ]; then flags=(-DQA); fi
swiftc ${flags[@]+"${flags[@]}"} -parse-as-library -target arm64-apple-macosx15.0 -swift-version 5 -module-cache-path "$build/SwiftModules" "${mode[@]}" mac/*.swift
if [ "${1:-}" != check ]; then
 cp "$build/OrbitalMLX" "$app/Contents/MacOS/"
 cp mac/Info.plist "$app/Contents/"
 mkdir -p "$app/Contents/Resources/engine"
 cp engine/*.py engine/catalog.json "$app/Contents/Resources/engine/"
 if [ -e "$build/AppIcon.icns" ];then cp "$build/AppIcon.icns" "$app/Contents/Resources/";fi
 codesign -f -s - --timestamp=none "$app"
fi
