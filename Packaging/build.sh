#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  printf '%s\n' 'Build on macOS 14 or later with Swift and the macOS SDK.' >&2
  exit 1
fi
mode=preview
product_zip=Pixel-Duet-macOS.zip
if [[ "${PIXEL_LOCAL_UPDATES:-0}" == 1 ]]; then
  [[ "${PIXEL_SIGNED_UPDATES:-0}" != 1 && -z "${PIXEL_DEVELOPER_ID:-}${PIXEL_UPDATE_TEAM:-}${PIXEL_NOTARY_PROFILE:-}" ]] || {
    echo "Local ad-hoc enrollment and Developer ID release modes are mutually exclusive." >&2; exit 1;
  }
  : "${PIXEL_LOCAL_UPDATE_PUBLIC_KEY:?Provide the existing enrolled Pixel Duet public key}"
  mode=local
  product_zip=Pixel-Duet-local-macOS.zip
  local_key="$(python3 Packaging/Updates/local-key.py "$PIXEL_LOCAL_UPDATE_PUBLIC_KEY")"
  git diff --quiet HEAD -- Package.swift Packaging Sources Tests/PetsRuntimeTests Tests/PetsTelemetryTests || {
    echo "Commit the app source and packaging inputs before local enrollment." >&2; exit 1;
  }
elif [[ "${PIXEL_SIGNED_UPDATES:-0}" == 1 ]]; then
  mode=production
  bash Packaging/Updates/prepare.sh preflight
fi
dest="${1:-$PWD/dist}"
mkdir -p "$dest"
if [[ -e "$dest/Pixel Duet.app" || -e "$dest/$product_zip" || -e "$dest/$product_zip.sha256" ]]; then
  printf '%s\n' 'Use a fresh output folder to preserve previous builds.' >&2
  exit 1
fi
temp="$(mktemp -d "$dest/.staging.XXXXXX")"
trap '[[ -d "$temp" ]] && rm -rf "$temp"' EXIT
app="$temp/Pixel Duet.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
build_args=(-c release)
if [[ "$mode" != preview ]]; then
  build_args+=(--scratch-path "$temp/swift")
fi
if [[ "$mode" == local ]]; then
  # The public trust anchor is compiled into this isolated snapshot, never into tracked source.
  mkdir "$temp/source"
  git archive HEAD Package.swift Sources Tests/PetsRuntimeTests Tests/PetsTelemetryTests | tar -x -C "$temp/source"
  printf 'enum PixelLocalEnrollment { static let publicKey = "%s" }\n' "$local_key" \
    > "$temp/source/Sources/PixelDuet/Updates/PixelLocalEnrollment.generated.swift"
  printf '%s\n' "$local_key" > "$temp/local-public.txt"
  build_args+=(--package-path "$temp/source")
fi
if [[ "${PIXEL_UNIVERSAL:-0}" == 1 ]]; then
  build_args+=(--arch arm64 --arch x86_64)
fi
swift build "${build_args[@]}"
bin="$(swift build "${build_args[@]}" --show-bin-path)"
install -m 755 "$bin/PixelDuet" "$app/Contents/MacOS/PixelDuet"
cp Packaging/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
/usr/bin/strip -S "$app/Contents/MacOS/PixelDuet"
case "$mode" in
  local) bash Packaging/Updates/prepare.sh embed-local "$app" "$temp/swift" "$temp/local-public.txt" ;;
  production) bash Packaging/Updates/prepare.sh embed "$app" "$temp/swift" ;;
esac
plutil -lint "$app/Contents/Info.plist"
if [[ -n "${PIXEL_DEVELOPER_ID:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$PIXEL_DEVELOPER_ID" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict --deep "$app"
if [[ "$mode" == production ]]; then
  bash Packaging/Updates/prepare.sh notarize "$app" "$temp"
  ditto -c -k --sequesterRsrc --keepParent "$app" "$temp/$product_zip"
  ditto -x -k "$temp/$product_zip" "$temp/archive-verification"
  xcrun stapler validate "$temp/archive-verification/Pixel Duet.app"
elif [[ "$mode" == local ]]; then
  ditto -c -k --sequesterRsrc --keepParent "$app" "$temp/$product_zip"
else
  ditto -c -k --norsrc --noextattr --noqtn --keepParent "$app" "$temp/$product_zip"
fi
mv "$temp/$product_zip" "$dest/$product_zip"
mv "$app" "$dest/"
( cd "$dest" && shasum -a 256 "$product_zip" > "$product_zip.sha256" )
