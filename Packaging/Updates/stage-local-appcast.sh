#!/bin/bash
# Stage the enrolled Mac-only channel; never publishes, enrolls a key or installs anything.
set -euo pipefail
[[ $# == 4 ]] || { printf 'Usage: %s LOCAL_ZIP SPARKLE_BIN PREVIOUS_SIGNED_XML_OR_--first-release NEW_STAGING_DIR\n' "$0" >&2; exit 2; }
archive="$1"; tools="$2"; previous="$3"; out="$4"
name=Pixel-Duet-local-macOS.zip
updates="$(cd "$(dirname "$0")" && pwd)"
: "${PIXEL_LOCAL_UPDATE_PUBLIC_KEY:?Provide the existing enrolled public key file}"
: "${PIXEL_LOCAL_SPARKLE_ACCOUNT:?Provide the existing dedicated Sparkle Keychain account}"
[[ "${archive##*/}" == "$name" && -f "$archive" && ! -e "$out" && ! -L "$out" ]]
[[ "$(stat -f %z "$archive")" -le 16777216 ]]
key="$(python3 "$updates/local-key.py" "$PIXEL_LOCAL_UPDATE_PUBLIC_KEY")"
[[ "$("$tools/generate_keys" -p --account "$PIXEL_LOCAL_SPARKLE_ACCOUNT")" == "$key" ]] || {
  echo "The existing Sparkle account does not match the enrolled key." >&2; exit 1;
}
temp="$(mktemp -d "${TMPDIR:-/tmp}/pixelduet-local-appcast.XXXXXX")"
trap 'rm -rf "$temp"' EXIT
cp "$archive" "$temp/$name"
archive="$temp/$name"
[[ "$(stat -f %z "$archive")" -le 16777216 ]]
if [[ "$previous" != --first-release ]]; then
  cp "$previous" "$temp/previous.xml"
  previous="$temp/previous.xml"
  "$tools/sign_update" --account "$PIXEL_LOCAL_SPARKLE_ACCOUNT" --verify "$previous"
fi
python3 - "$archive" <<'PY'
from pathlib import PurePosixPath
from zipfile import ZipFile
import stat
import sys

with ZipFile(sys.argv[1]) as package:
    for item in package.infolist():
        p = PurePosixPath(item.filename)
        if p.is_absolute() or not p.parts or ".." in p.parts or p.parts[0] not in {"Pixel Duet.app", "__MACOSX"}:
            raise SystemExit("Unexpected ZIP path.")
        if stat.S_ISLNK(item.external_attr >> 16):
            target = PurePosixPath(package.read(item).decode("utf-8"))
            if target.is_absolute() or ".." in target.parts:
                raise SystemExit("ZIP symlinks must stay inside the packaged bundle.")
    if sum(item.file_size for item in package.infolist()) > 128 * 1024 * 1024:
        raise SystemExit("Unexpected expanded archive size.")
PY
ditto -x -k "$archive" "$temp/unpacked"
app="$temp/unpacked/Pixel Duet.app"
plist="$app/Contents/Info.plist"
codesign --verify --deep --strict -R '=identifier "com.sebasidian.pixelduet"' "$app"
codesign -d --verbose=4 "$app" 2>&1 | grep -F 'Signature=adhoc' >/dev/null
[[ "$(plutil -extract PixelUpdateLocalChannel raw "$plist")" == true ]]
[[ "$(plutil -extract SUPublicEDKey raw "$plist")" == "$key" ]]
# Reject bad metadata and old builds before requesting a private-key signature.
python3 - "$plist" "$archive" "$previous" "$temp/local-appcast.xml" <<'PY'
import plistlib
import re
import sys
from pathlib import Path
from xml.etree import ElementTree as ET

plist, archive, previous, out = sys.argv[1:]
meta = plistlib.loads(Path(plist).read_bytes())
flags = dict(SURequireSignedFeed=True, SUVerifyUpdateBeforeExtraction=True, SUAllowsAutomaticUpdates=False,
             SUAutomaticallyUpdate=False, SUEnableAutomaticChecks=False, SUEnableSystemProfiling=False,
             SUSignedFeedFailureExpirationInterval=0,
             SUFeedURL="https://raw.githubusercontent.com/sundaysebasidian-byte/PixelDuet/trunk/updates/local-appcast.xml")
if any(type(meta.get(k)) is not type(v) or meta[k] != v for k, v in flags.items()):
    raise SystemExit("Archive is not configured for this authenticated local channel.")
ns = "http://www.andymatuschak.org/xml-namespaces/sparkle"
semver = r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"
numeric = r"[1-9][0-9]{0,17}"

def valid(v, b):
    return len(v) <= 128 and re.fullmatch(semver, v) and re.fullmatch(numeric, b)

version, build = meta["CFBundleShortVersionString"], meta["CFBundleVersion"]
if not valid(version, build):
    raise SystemExit("Invalid app version or build.")
if previous != "--first-release":
    items = ET.parse(previous).findall("./channel/item")
    if len(items) != 1:
        raise SystemExit("The previous signed local feed must contain exactly one item.")
    old = items[0]
    pv = old.findtext(f"{{{ns}}}shortVersionString", "")
    pb = old.findtext(f"{{{ns}}}version", "")
    if (not valid(pv, pb) or tuple(map(int, version.split("."))) <= tuple(map(int, pv.split(".")))
        or int(build) <= int(pb)):
        raise SystemExit("Both local version and build must increase.")
ET.register_namespace("sparkle", ns)
rss = ET.Element("rss", version="2.0")
channel = ET.SubElement(rss, "channel")
ET.SubElement(channel, "title").text = "Pixel Duet (enrolled Mac channel)"
ET.SubElement(channel, "description").text = "Updates for explicitly enrolled, locally built Pixel Duet apps"
ET.SubElement(channel, "link").text = "https://github.com/sundaysebasidian-byte/PixelDuet"
item = ET.SubElement(channel, "item")
ET.SubElement(item, "title").text = f"Pixel Duet {version}"
ET.SubElement(item, f"{{{ns}}}version").text = build
ET.SubElement(item, f"{{{ns}}}shortVersionString").text = version
ET.SubElement(item, f"{{{ns}}}minimumSystemVersion").text = meta["LSMinimumSystemVersion"]
ET.SubElement(item, "enclosure", url=f"https://github.com/sundaysebasidian-byte/PixelDuet/releases/download/v{version}/Pixel-Duet-local-macOS.zip",
              length=str(Path(archive).stat().st_size), type="application/octet-stream",
              attrib={f"{{{ns}}}installationType": "application", f"{{{ns}}}edSignature": "__PIXEL_DUET_ARCHIVE_SIGNATURE__"})
ET.indent(rss)
Path(out).write_bytes(ET.tostring(rss, encoding="utf-8", xml_declaration=True) + b"\n")
PY
signature="$("$tools/sign_update" --account "$PIXEL_LOCAL_SPARKLE_ACCOUNT" -p "$archive")"
"$tools/sign_update" --account "$PIXEL_LOCAL_SPARKLE_ACCOUNT" --verify "$archive" "$signature"
python3 - "$temp/local-appcast.xml" "$signature" <<'PY'
import base64
import sys
from pathlib import Path

p = Path(sys.argv[1])
signature = sys.argv[2].encode("ascii")
data = p.read_bytes()
marker = b"__PIXEL_DUET_ARCHIVE_SIGNATURE__"
if len(base64.b64decode(signature, validate=True)) != 64 or data.count(marker) != 1:
    raise SystemExit("Unexpected archive signature or feed template.")
p.write_bytes(data.replace(marker, signature))
PY
"$tools/sign_update" --account "$PIXEL_LOCAL_SPARKLE_ACCOUNT" "$temp/local-appcast.xml"
"$tools/sign_update" --account "$PIXEL_LOCAL_SPARKLE_ACCOUNT" --verify "$temp/local-appcast.xml"
mkdir -m 700 "$out"
cp "$temp/local-appcast.xml" "$archive" "$out/"
printf 'Verified local-channel appcast and ZIP staged in %s; nothing was published.\n' "$out"
