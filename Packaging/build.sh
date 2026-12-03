#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  printf '%s\n' 'Build on macOS 14 or later with Swift and the macOS SDK.' >&2
  exit 1
fi
dest="${1:-$PWD/dist}"
mkdir -p "$dest"
if [[ -e "$dest/Pixel Duet.app" || -e "$dest/Pixel-Duet-macOS.zip" || -e "$dest/Pixel-Duet-macOS.zip.sha256" ]]; then
  printf '%s\n' 'Use a fresh output folder to preserve previous builds.' >&2
  exit 1
fi
temp="$(mktemp -d "$dest/.staging.XXXXXX")"
trap '[[ -d "$temp" ]] && rm -rf "$temp"' EXIT
app="$temp/Pixel Duet.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
build_args=(-c release)
if [[ "${PIXEL_UNIVERSAL:-0}" == 1 ]]; then
  build_args+=(--arch arm64 --arch x86_64)
fi
swift build "${build_args[@]}"
bin="$(swift build "${build_args[@]}" --show-bin-path)"
install -m 755 "$bin/PixelDuet" "$app/Contents/MacOS/PixelDuet"
cp Packaging/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
/usr/bin/strip -S "$app/Contents/MacOS/PixelDuet"
plutil -lint "$app/Contents/Info.plist"
if [[ -n "${PIXEL_DEVELOPER_ID:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$PIXEL_DEVELOPER_ID" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$app" "$temp/Pixel-Duet-macOS.zip"
mv "$temp/Pixel-Duet-macOS.zip" "$dest/Pixel-Duet-macOS.zip"
mv "$app" "$dest/"
( cd "$dest" && shasum -a 256 Pixel-Duet-macOS.zip > Pixel-Duet-macOS.zip.sha256 )
