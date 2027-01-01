#!/bin/bash
set -euo pipefail
if [[ $# != 1 || ! -d "${1:-}" ]]; then
  echo "Usage: bash scripts/qa.sh /path/to/local-model" >&2
  exit 2
fi
ORBITAL_MODEL="$(cd "$1" && pwd -P)"
cd "$(dirname "$0")/.."
if [[ ! -f "../build/Orbital MLX.app/Contents/Resources/QA-build" ]]; then
  echo "请先执行 bash scripts/compile.sh qa，测试脚本不会启动发行构建。" >&2
  exit 1
fi
build="$(cd ../build && pwd -P)"
codesign --verify --strict "$build/Orbital MLX.app"
ORBITAL_QA=$(mktemp -d "$build/review.XXXXXX")
export ORBITAL_MODEL ORBITAL_QA
echo "QA $ORBITAL_QA"
log="$ORBITAL_QA/inspect.log"
status=0
"$build/Orbital MLX.app/Contents/MacOS/OrbitalMLX" 2>"$log" || status=$?
tail -n 20 "$log"
if [[ $status != 0 ]] || grep -Eq '^(FAILED|FATAL)' "$log" || ! grep -qx FINISHED "$log"; then
  echo "界面回归未通过。日志在 $log" >&2
  exit 1
fi
