#!/bin/bash
# No app bundle, signing identity, model weights or external listeners required.
set -euo pipefail
cd "$(dirname "$0")/.."

scope=${1:-all}
case "$scope" in
  all|python|swift) ;;
  *) echo "Usage: bash scripts/check.sh [python|swift]" >&2; exit 2 ;;
esac

if [[ "$scope" != swift ]]; then
  for script in scripts/*.sh; do bash -n "$script"; done
  runner=(uv run --isolated --no-project --python 3.12 --with-requirements requirements-test.in)
  "${runner[@]}" ruff check --no-cache engine scripts tests
  "${runner[@]}" python -B -m unittest discover -s tests -v
fi

if [[ "$scope" != python ]]; then
  if [[ "$(uname -s)" != Darwin && "$scope" == all ]] && ! command -v swiftc >/dev/null; then
    echo "未找到 swiftc，已跳过 Swift 测试。完整应用的类型检查需要 macOS。"
    exit 0
  fi
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/orbital-check.XXXXXXXX")
  trap 'rm -rf -- "$tmp"' EXIT
  for suite in Workflow ChatRecovery; do
    swiftc -parse-as-library -swift-version 5 "mac/$suite.swift" "tests/${suite}Tests.swift" \
      -o "$tmp/$suite"
    "$tmp/$suite"
  done
  if [[ "$(uname -s)" == Darwin ]]; then
    bash scripts/compile.sh check
    # Exercise the real controller with an in-memory transport and no app bundle.
    swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx15.0" \
      mac/{Controller,Types,Workflow,ChatRecovery,Device,GPU,Design}.swift \
      tests/ControllerTests.swift -o "$tmp/ControllerTests"
    "$tmp/ControllerTests"
  else
    echo "已执行独立 Swift 测试。完整应用的类型检查需要 macOS。"
  fi
fi
