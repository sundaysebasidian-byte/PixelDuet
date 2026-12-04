#!/bin/bash
# Write a signed one-item release feed locally; never uploads or edits a live feed.
set -euo pipefail
if [[ $# != 4 ]]; then
  echo "Usage: bash $0 BUILT_ZIP VERIFIED_SPARKLE_BIN PREVIOUS_XML_OR_--first-release NEW_STAGING_DIR" >&2
  exit 2
fi
archive="$1"; tools="$2"; previous="$3"; out="$4"
updates="$(cd "$(dirname "$0")" && pwd)"
public="$updates/public-ed25519.txt"
: "${PIXEL_SPARKLE_ACCOUNT:?Provide the dedicated existing Pixel Duet Sparkle Keychain account}"
: "${PIXEL_UPDATE_TEAM:?Provide the expected Apple Developer ID team}"
[[ "$PIXEL_UPDATE_TEAM" =~ ^[A-Z0-9]{10}$ && ${archive##*/} == Pixel-Duet-macOS.zip && -f "$archive" && -f "$public" ]]
git -C "$updates" show HEAD:Packaging/Updates/public-ed25519.txt | cmp -s - "$public" || {
  echo "The update key on disk must match the reviewed, committed file." >&2; exit 1;
}
[[ "$out" = /* ]] || out="$PWD/$out"
[[ ! -e "$out" && ! -L "$out" ]] || { echo "Choose a new, unused staging path." >&2; exit 1; }
[[ "$(stat -f %z "$archive")" -le 16777216 ]] || { echo "ZIP exceeds the updater's limit." >&2; exit 1; }

key="$(cat "$public")"
[[ "$("$tools/generate_keys" -p --account "$PIXEL_SPARKLE_ACCOUNT")" == "$key" ]] || {
  echo "The existing Keychain key does not match the committed Pixel Duet update key." >&2; exit 1;
}
temp="$(mktemp -d "${TMPDIR:-/tmp}/pixelduet-appcast.XXXXXX")"
trap 'rm -rf "$temp"' EXIT
mkdir "$temp/unpacked"
cp "$archive" "$temp/Pixel-Duet-macOS.zip"
archive="$temp/Pixel-Duet-macOS.zip"
[[ "$(stat -f %z "$archive")" -le 16777216 ]]
if [[ "$previous" != --first-release ]]; then
  cp "$previous" "$temp/previous.xml"
  previous="$temp/previous.xml"
fi
ditto -x -k "$archive" "$temp/unpacked"
app="$temp/unpacked/Pixel Duet.app"
plist="$app/Contents/Info.plist"
requirement="anchor apple generic and identifier \"com.sebasidian.pixelduet\" and certificate leaf[subject.OU] = \"$PIXEL_UPDATE_TEAM\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
codesign --verify --deep --strict -R "=$requirement" "$app"
xcrun stapler validate "$app"
spctl --assess --type execute "$app"
[[ "$(plutil -extract SUPublicEDKey raw "$plist")" == "$key" ]]
[[ "$(plutil -extract PixelUpdateTeamIdentifier raw "$plist")" == "$PIXEL_UPDATE_TEAM" ]]
[[ "$(plutil -extract SURequireSignedFeed raw "$plist")" == true ]]
[[ "$(plutil -extract SUVerifyUpdateBeforeExtraction raw "$plist")" == true ]]
[[ "$(plutil -extract SUFeedURL raw "$plist")" == https://raw.githubusercontent.com/sundaysebasidian-byte/PixelDuet/trunk/updates/appcast.xml ]]
if [[ "$previous" != --first-release ]]; then
  "$tools/sign_update" --account "$PIXEL_SPARKLE_ACCOUNT" --verify "$previous"
fi
signature="$("$tools/sign_update" --account "$PIXEL_SPARKLE_ACCOUNT" -p "$archive")"
"$tools/sign_update" --account "$PIXEL_SPARKLE_ACCOUNT" --verify "$archive" "$signature"
python3 - "$plist" "$archive" "$previous" "$signature" "$temp/appcast.xml" <<'PY'
import base64
import plistlib
import re
import sys
from pathlib import Path
from xml.etree import ElementTree as ET

plist, archive, previous, signature, out = sys.argv[1:]
meta = plistlib.loads(Path(plist).read_bytes())
version, build = meta["CFBundleShortVersionString"], meta["CFBundleVersion"]
semver = r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"
build_pattern = r"[1-9][0-9]{0,17}"
if not re.fullmatch(semver, version) or len(version) > 128 or not re.fullmatch(build_pattern, build):
    raise SystemExit("An ordinary stable X.Y.Z release and positive numeric build are required.")
if len(base64.b64decode(signature, validate=True)) != 64:
    raise SystemExit("Unexpected archive signature.")
ns = "http://www.andymatuschak.org/xml-namespaces/sparkle"
if previous != "--first-release":
    items = ET.parse(previous).findall("./channel/item")
    if len(items) != 1:
        raise SystemExit("Expected exactly one item in the previous signed Pixel Duet appcast.")
    old = items[0]
    old_version = old.findtext(f"{{{ns}}}shortVersionString", "")
    old_build = old.findtext(f"{{{ns}}}version", "")
    if (not re.fullmatch(semver, old_version) or not re.fullmatch(build_pattern, old_build)
        or tuple(map(int, version.split("."))) <= tuple(map(int, old_version.split(".")))
        or int(build) <= int(old_build)):
        raise SystemExit("Version and build must both increase versus the live signed feed.")
ET.register_namespace("sparkle", ns)
rss = ET.Element("rss", version="2.0")
channel = ET.SubElement(rss, "channel")
ET.SubElement(channel, "title").text = "Pixel Duet"
ET.SubElement(channel, "link").text = "https://github.com/sundaysebasidian-byte/PixelDuet"
ET.SubElement(channel, "description").text = "Stable Pixel Duet releases"
item = ET.SubElement(channel, "item")
ET.SubElement(item, "title").text = f"Pixel Duet {version}"
ET.SubElement(item, f"{{{ns}}}version").text = build
ET.SubElement(item, f"{{{ns}}}shortVersionString").text = version
ET.SubElement(item, f"{{{ns}}}minimumSystemVersion").text = meta["LSMinimumSystemVersion"]
ET.SubElement(item, "enclosure", url=f"https://github.com/sundaysebasidian-byte/PixelDuet/releases/download/v{version}/Pixel-Duet-macOS.zip",
              length=str(Path(archive).stat().st_size), type="application/octet-stream",
              attrib={f"{{{ns}}}installationType": "application", f"{{{ns}}}edSignature": signature})
ET.indent(rss)
Path(out).write_bytes(ET.tostring(rss, encoding="utf-8", xml_declaration=True) + b"\n")
PY
"$tools/sign_update" --account "$PIXEL_SPARKLE_ACCOUNT" "$temp/appcast.xml"
"$tools/sign_update" --account "$PIXEL_SPARKLE_ACCOUNT" --verify "$temp/appcast.xml"
mkdir -m 700 "$out"
cp "$temp/appcast.xml" "$archive" "$out/"
( cd "$out"; shasum -a 256 Pixel-Duet-macOS.zip > Pixel-Duet-macOS.zip.sha256 )
printf '%s\n' "Verified local appcast: $out/appcast.xml" "Upload and verify matching tagged release ZIP before publishing the byte-identical feed."
