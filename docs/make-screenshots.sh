#!/usr/bin/env bash
# Renders the README screenshots inside the try image. Run from your machine:  bash tests/try.sh screenshots
set -euo pipefail
out=${1:?Usage: make-screenshots.sh OUTPUT_DOCS_DIR}
cd "$(dirname "$0")/.."
eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
export PATH="$HOME/.local/bin:$PATH"
mkdir -p "$out/screenshots"
shot() { uv run -q --python 3.12 --with pyte --with pillow docs/make-demo.py --scene "$1" --cols "$2" --out "$3" "${@:4}"; }
shot main 100 "$out/screenshot.png" --rows 60
for scene in doctor org spec-check spec-diff pulsar convert login memory; do shot "$scene" 92 "$out/screenshots/$scene.png"; done
