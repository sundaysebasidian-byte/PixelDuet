#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
public="Packaging/Updates/public-ed25519.txt"
bundle="com.sebasidian.pixelduet"
sparkle_rev="ab7d71291238df6e0492143b120c9b696a35f603"

preflight() {
  : "${PIXEL_DEVELOPER_ID:?Use an existing Developer ID Application signing identity}"
  : "${PIXEL_UPDATE_TEAM:?Provide the matching 10-character Apple team identifier}"
  : "${PIXEL_NOTARY_PROFILE:?Provide an existing notarytool keychain profile}"
  [[ "$PIXEL_UPDATE_TEAM" =~ ^[A-Z0-9]{10}$ ]] || { echo "Invalid Apple team identifier." >&2; exit 1; }
  [[ "$PIXEL_DEVELOPER_ID" == "Developer ID Application: "* ]] || { echo "A Developer ID Application identity is required." >&2; exit 1; }
  [[ -f "$public" ]] && git ls-files --error-unmatch -- "$public" >/dev/null || { echo "A reviewed, committed Pixel Duet Ed25519 public key is required." >&2; exit 1; }
  git show "HEAD:$public" | cmp - "$public" >/dev/null || { echo "The local update key differs from the committed public key." >&2; exit 1; }
  python3 - "$public" <<'PY'
import base64, sys
from pathlib import Path
assert len(base64.b64decode(Path(sys.argv[1]).read_text().strip(), validate=True)) == 32
PY
  security find-identity -v -p codesigning | grep -F "\"$PIXEL_DEVELOPER_ID\"" >/dev/null || { echo "The locally available Developer ID Application identity does not match." >&2; exit 1; }
}
requirement="anchor apple generic and identifier \"$bundle\" and certificate leaf[subject.OU] = \"${PIXEL_UPDATE_TEAM:-}\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"

case "${1:-}" in
  preflight)
    [[ -z "$(git status --porcelain --untracked-files=normal)" ]] || { echo "Build the signed update on a clean committed checkout." >&2; exit 1; }
    preflight ;;
  embed|embed-local)
    app="$2"; swift="$3"
    if [[ "$1" == embed ]]; then
      preflight
      flags=(--force --sign "$PIXEL_DEVELOPER_ID" --options runtime --timestamp)
      mode=production
    else
      [[ "${PIXEL_LOCAL_UPDATES:-0}" == 1 && "${PIXEL_SIGNED_UPDATES:-0}" != 1 ]] || exit 1
      public="$4"
      python3 Packaging/Updates/local-key.py "$public" >/dev/null
      flags=(--force --sign -)
      mode=local
    fi
    [[ "$(git -C "$swift/checkouts/Sparkle" rev-parse HEAD)" == "$sparkle_rev" ]]
    src="$swift/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
    fw="$app/Contents/Frameworks/Sparkle.framework"
    mkdir -p "$app/Contents/Frameworks" "$app/Contents/Resources/Licenses"
    ditto "$src" "$fw"
    for helper in Autoupdate Updater.app XPCServices/Downloader.xpc XPCServices/Installer.xpc; do
      codesign "${flags[@]}" --preserve-metadata=entitlements "$fw/Versions/Current/$helper"
    done
    codesign "${flags[@]}" "$fw"
    codesign --verify --strict --deep "$fw"
    cp "$swift/checkouts/Sparkle/LICENSE" "$app/Contents/Resources/Licenses/Sparkle.txt"
    python3 - "$public" "$app/Contents/Info.plist" "$mode" "${PIXEL_UPDATE_TEAM:-}" <<'PY'
import plistlib, sys
from pathlib import Path
p = Path(sys.argv[2])
info = plistlib.loads(p.read_bytes())
mode = sys.argv[3]
feed = "https://raw.githubusercontent.com/sundaysebasidian-byte/PixelDuet/trunk/updates/"
if mode == "local":
    info.update(SUFeedURL=feed + "local-appcast.xml", PixelUpdateLocalChannel=True)
else:
    info.update(SUFeedURL=feed + "appcast.xml", PixelUpdateTeamIdentifier=sys.argv[4])
info.update(
    SUPublicEDKey=Path(sys.argv[1]).read_text().strip(),
    SUVerifyUpdateBeforeExtraction=True, SURequireSignedFeed=True,
    SUSignedFeedFailureExpirationInterval=0, SUAllowsAutomaticUpdates=False,
    SUAutomaticallyUpdate=False, SUEnableAutomaticChecks=False, SUEnableSystemProfiling=False,
    NSAppTransportSecurity={"NSAllowsLocalNetworking": True}
)
p.write_bytes(plistlib.dumps(info, sort_keys=False))
PY
    ;;
  notarize)
    preflight
    app="$2"; stage="$3"
    codesign --verify --strict --deep -R "=$requirement" "$app"
    ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/NotarizationInput.zip"
    xcrun notarytool submit "$stage/NotarizationInput.zip" --keychain-profile "$PIXEL_NOTARY_PROFILE" --wait --output-format json > "$stage/notary.json"
    [[ "$(plutil -extract status raw "$stage/notary.json")" == Accepted ]]
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute "$app"
    ;;
  *) exit 2 ;;
esac
