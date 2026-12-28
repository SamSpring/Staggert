#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
archive=.build/Sparkle-2.11.1.tar.xz
if [[ ! -f "$archive" ]]; then
  curl -fsSL https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-2.11.1.tar.xz -o "$archive.tmp"
  mv "$archive.tmp" "$archive"
fi
echo "d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98  $archive" | shasum -a 256 -c -
mkdir "$1"
tar -xf "$archive" -C "$1"
