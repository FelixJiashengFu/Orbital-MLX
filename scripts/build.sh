#!/bin/bash
# Source build for Apple Silicon. Run from an unpacked source folder.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p ../build
build="$(cd ../build && pwd -P)"
app="$build/Orbital MLX.app"
if [[ "$(uname -m)" != "arm64" ]]; then echo '需要 Apple Silicon 原生终端。' >&2; exit 1;fi
if [[ -e "$app" ]]; then echo "请先移走已有构建 $app ，或在新的上级目录中构建。"; exit 1;fi
if [[ ! -e "$build/venv/bin/python" ]]; then uv venv --managed-python --python 3.12 "$build/venv";fi
py="$build/venv/bin/python"
uv pip install --no-deps --python "$py" -r requirements.lock
"$py" -B -m unittest discover -s tests -v
mkdir -p "$app/Contents/Resources" "$build/SwiftModules"
runtime="$app/Contents/Resources/runtime"
"$py" -B scripts/stage.py "$runtime"
SSL_CERT_FILE="${SSL_CERT_FILE:-$("$py" -m certifi)}" "$py" -B scripts/backends.py "$runtime"
swiftc -module-cache-path "$build/SwiftModules" scripts/icon.swift -o "$build/icon"
"$build/icon" "$build/AppIcon.iconset"
iconutil -c icns "$build/AppIcon.iconset"
bash scripts/compile.sh
codesign --verify --deep --strict --verbose=2 "$app"
echo "成品在 $app"
