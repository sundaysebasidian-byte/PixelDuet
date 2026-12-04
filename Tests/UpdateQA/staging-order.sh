#!/bin/bash
# Requires a throwaway enrolled app ZIP and the disposable public key used to build it.
set -euo pipefail
cd "$(dirname "$0")/../.."
archive="$1"; export TEST_LOCAL_UPDATE_KEY="$2"
dir="$(mktemp -d "${TMPDIR:-/tmp}/pixel-staging-order.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
mkdir "$dir/tools" "$dir/prior-extract"
ditto -x -k "$archive" "$dir/prior-extract"
plist="$dir/prior-extract/Pixel Duet.app/Contents/Info.plist"
build="$(plutil -extract CFBundleVersion raw "$plist")"
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
cat > "$dir/current.xml" <<EOF
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
<sparkle:version>$build</sparkle:version><sparkle:shortVersionString>$version</sparkle:shortVersionString>
</item></channel></rss>
EOF
cat > "$dir/tools/generate_keys" <<'BASH'
#!/bin/bash
cat "$TEST_LOCAL_UPDATE_KEY"
BASH
export TEST_SIGNATURE_CALLS="$dir/signature-attempts"
cat > "$dir/tools/sign_update" <<'BASH'
#!/bin/bash
if [[ "$3" == --verify && "$4" == */previous.xml ]]; then exit 0; fi
printf '%s\n' 'sign or archive verification called' >> "$TEST_SIGNATURE_CALLS"
exit 19
BASH
chmod 700 "$dir/tools/generate_keys" "$dir/tools/sign_update"
if PIXEL_LOCAL_UPDATE_PUBLIC_KEY="$2" PIXEL_LOCAL_SPARKLE_ACCOUNT=TEST_ONLY \
   bash Packaging/Updates/stage-local-appcast.sh "$archive" "$dir/tools" "$dir/current.xml" "$dir/output" > "$dir/rejected.log" 2>&1; then
    echo "Repeat version unexpectedly reached the signer." >&2; exit 1
fi
grep -F 'Both local version and build must increase.' "$dir/rejected.log"
[[ ! -e "$TEST_SIGNATURE_CALLS" && ! -e "$dir/output" ]]
echo "PASS rejected a non-increasing enrolled app before signing the archive or writing output"
