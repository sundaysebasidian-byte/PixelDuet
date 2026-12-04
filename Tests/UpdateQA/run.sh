#!/bin/bash
# Native offline transport/crypto tests. The test fixture never starts the Sparkle installer.
set -euo pipefail
cd "$(dirname "$0")/../.."
sparkle="$(cd "${1:?Provide the parent directory of the official Sparkle.framework}" && pwd)"
stage="$(mktemp -d "${TMPDIR:-/tmp}/pixel-update-qa.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
swiftc -O -parse-as-library -target "$(uname -m)-apple-macosx14.0" -D PIXEL_SIGNED_UPDATES \
  -F "$sparkle" -Xlinker -rpath -Xlinker "$sparkle" \
  Sources/PixelDuet/Updates/*.swift Tests/UpdateQA/OfflineProbe.swift -o "$stage/probe"
"$stage/probe"
