#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
build="$(cd ../build && pwd -P)"
export ORBITAL_QA=$(mktemp -d "$build/review.XXXXXX")
export ORBITAL_MODEL="$1"
echo "QA $ORBITAL_QA"
"$build/Orbital MLX.app/Contents/MacOS/OrbitalMLX" 2>"$ORBITAL_QA/inspect.log"
tail -20 "$ORBITAL_QA/inspect.log"
