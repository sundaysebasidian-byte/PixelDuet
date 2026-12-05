#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -target "$(uname -m)-apple-macosx14.0" -parse-as-library Sources/PixelDuet/Desktop/DesktopPlacement.swift Tests/DesktopQA/PlacementProbe.swift -o "$tmp/placement"
"$tmp/placement"
# Project contains no whitespace in Swift source paths; skip the app entry point.
swiftc -target "$(uname -m)-apple-macosx14.0" -parse-as-library $(find Sources/PixelDuet -name '*.swift' ! -name main.swift) Tests/DesktopQA/WindowProbe.swift -o "$tmp/window"
"$tmp/window" "$@"

case " $* " in
  *" --duets "*)
    swiftc -j 2 -target "$(uname -m)-apple-macosx14.0" -parse-as-library $(find Sources/PixelDuet -name '*.swift' ! -name main.swift) Tests/DesktopQA/DuetMenuProbe.swift -o "$tmp/duets"
    "$tmp/duets" "$@"
    ;;
esac

case " $* " in
  *" --resume "*)
    swiftc -j 2 -target "$(uname -m)-apple-macosx14.0" -parse-as-library $(find Sources/PixelDuet -name '*.swift' ! -name main.swift) Tests/DesktopQA/LifecycleProbe.swift -o "$tmp/resume"
    "$tmp/resume"
    "$tmp/resume" --pixels
    ;;
esac

case " $* " in
  *" --input "*)
    swiftc -j 2 -target "$(uname -m)-apple-macosx14.0" -parse-as-library $(find Sources/PixelDuet -name '*.swift' ! -name main.swift) Tests/DesktopQA/InputProbe.swift -o "$tmp/input"
    "$tmp/input"
    ;;
esac

case " $* " in
  *" --soak "*)
    swiftc -j 2 -target "$(uname -m)-apple-macosx14.0" -parse-as-library $(find Sources/PixelDuet -name '*.swift' ! -name main.swift) Tests/DesktopQA/NativeSoak.swift -o "$tmp/soak"
    "$tmp/soak" "${PIXEL_DUET_SOAK_SECONDS:-120}" "$@"
    ;;
esac
