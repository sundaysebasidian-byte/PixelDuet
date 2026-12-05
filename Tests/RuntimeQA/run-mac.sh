#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -O -target "$(uname -m)-apple-macosx14.0" -parse-as-library Sources/PixelDuet/Desktop/PixelCanvas.swift Sources/PixelDuet/Runtime/*.swift Sources/PixelDuet/Art/*.swift Tests/RuntimeQA/SceneProbe.swift -o "$tmp/scene"
"$tmp/scene" "$@"
