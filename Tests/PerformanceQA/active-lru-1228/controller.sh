#!/bin/bash
set -Eeuo pipefail
umask 077
MODE="${1:?mode}"
ROOT="$(cd "$(dirname "$0")" && pwd -P)"
BASE=7dd710b6a9f49dc1c242ba08450a4ef81103c83d
HEAD=46b0dd7e597a9da640fedfe6a253074e420aefbe
WORK="${RUNNER_TEMP:?}/pixel-lru-work"
EVID="${RUNNER_TEMP:?}/pixel-lru-custody"
CHECKOUT="${GITHUB_WORKSPACE:?}"
mkdir -p "$EVID"
if [[ "$MODE" == prepare ]]; then
    test ! -e "$WORK"
    mkdir -p "$WORK/bin" "$EVID/active" "$EVID/diagnostic" "$EVID/ci-renders"
    cd "$CHECKOUT"
    test "$(git rev-parse HEAD)" = "${GITHUB_SHA:?}"
    # Workflow must be a single exact overlay commit directly atop the reviewed PR13 head.
    test "$(git rev-list --parents -n1 HEAD)" = "$GITHUB_SHA $HEAD"
    python3 "$ROOT/verify-overlay.py" "$CHECKOUT" "$ROOT" "$HEAD"
    # Only official immutable commit IDs, no moving source branch assumptions.
    git fetch --no-tags --depth=1 origin "$BASE" "$HEAD"
    git worktree add --detach "$WORK/base" "$BASE"
    git worktree add --detach "$WORK/head" "$HEAD"
    git worktree add --detach "$WORK/candidate" "$HEAD"
    test "$(git -C "$WORK/head" rev-parse 'HEAD^{tree}')" = 3a136b8e5aad6f938cafe3f918fd4e53b55508fb
    python3 "$ROOT/verify-sources.py" "$WORK" "$ROOT"
    (
      cd "$WORK/candidate"
      git apply --check "$ROOT/candidate.patch"
      git apply "$ROOT/candidate.patch"
      cmp Sources/PixelDuet/Art/PetSpriteArt.swift "$ROOT/candidate/PetSpriteArt.swift"
      cmp Sources/PixelDuet/Desktop/PixelCanvas.swift "$ROOT/candidate/PixelCanvas.swift"
      expected="$(printf '%s\n' Sources/PixelDuet/Art/PetSpriteArt.swift Sources/PixelDuet/Desktop/PixelCanvas.swift | LC_ALL=C sort)"
      test "$(git diff --name-only | LC_ALL=C sort)" = "$expected"
      git diff --check
      git add -- Sources/PixelDuet/Art/PetSpriteArt.swift Sources/PixelDuet/Desktop/PixelCanvas.swift
      git write-tree > "$EVID/candidate-tree.txt"
      test "$(cat "$EVID/candidate-tree.txt")" = 65319cba2c5eecbf36639539c5548f3762f29166
      git diff --cached --binary > "$EVID/actual-candidate.patch"
      # Verify actual reverse against the pristine exact input in a distinct disposable tree.
      git apply --reverse --check "$ROOT/candidate.patch"
    )
    python3 "$ROOT/verify-source-tree.py" "$WORK" "$EVID"
    {
      uname -a
      sw_vers
      swiftc --version
      printf 'github_qa_commit=%s\n' "$GITHUB_SHA"
      printf 'base=%s tree=%s\n' "$BASE" "$(git -C "$WORK/base" rev-parse 'HEAD^{tree}')"
      printf 'head=%s tree=%s\n' "$HEAD" "$(git -C "$WORK/head" rev-parse 'HEAD^{tree}')"
      printf 'candidate_tree=%s\n' "$(cat "$EVID/candidate-tree.txt")"
      shasum -a 256 "$ROOT/manifest.json" "$ROOT/thresholds.json" "$ROOT/candidate.patch" \
         "$ROOT/native-prep/AppLoadProbe-guarded.swift" "$ROOT/native-prep/AppLoadProbe-attribution.swift" \
         "$ROOT/exact-overlay/AppLoadProbe.swift" "$ROOT/exact-overlay/compare.py"
    } > "$EVID/identity.txt"
    cat "$EVID/identity.txt"
    exit 0
fi

test -f "$EVID/identity.txt"
test -d "$WORK/candidate"
cd "$CHECKOUT"
test "$(git rev-parse HEAD)" = "${GITHUB_SHA:?}"
logrun() {
    local label="$1"; shift
    local status=0 start
    start="$(date +%s)"
    "$@" > "$EVID/$label.log" 2>&1 || status=$?
    printf '%s\n' "$status" > "$EVID/$label.exit"
    printf '%s\n' "$(( $(date +%s) - start ))" > "$EVID/$label.wall-seconds"
    # Last lines for concise hosted log; complete raw preserved.
    tail -n 30 "$EVID/$label.log" || :
    return "$status"
}
compile() {
    local src="$1" probe="$2" output="$3"
    (
      cd "$src"
      local source_list="$WORK/source-list.$$"
      find Sources/PixelDuet -name '*.swift' ! -name main.swift -print | LC_ALL=C sort > "$source_list"
      test -s "$source_list"
      local files=()
      while IFS= read -r file; do files+=("$file"); done < "$source_list"
      test "${#files[@]}" -gt 0
      swiftc -O -j 2 -target "$(uname -m)-apple-macosx14.0" -parse-as-library "${files[@]}" "$probe" -o "$output"
    )
}
native_run() {
    local side="$1" binary="$2" prefix="$3" status=0
    "$binary" > "$prefix.json" 2> "$prefix.stderr" || status=$?
    printf '%s\n' "$status" > "$prefix.exit"
    printf 'actual %s %s exit=%s\n' "$side" "$(basename "$prefix")" "$status"
    return "$status"
}
case "$MODE" in
  ci)
    cd "$WORK/candidate"
    # Exact CI semantics from head CI; these are separate serial checks.
    logrun ci-01-art python3 Tests/Art/verify_art.py
    logrun ci-02-build swift build --jobs 2
    logrun ci-03-unit swift test --jobs 2
    logrun ci-04-scene sh Tests/RuntimeQA/run-mac.sh
    logrun ci-05-motion bash -c 'set -e; swiftc -parse-as-library Sources/PixelDuet/Desktop/PixelCanvas.swift Sources/PixelDuet/{Art,Runtime}/*.swift Tests/Art/MotionProbe.swift -o "$1/motion"; "$1/motion"' bash "$WORK/bin"
    logrun ci-06-wardrobe bash -c 'set -e; swiftc -O -parse-as-library Sources/PixelDuet/Art/*.swift Tests/Art/WardrobeProbe.swift -o "$1/wardrobe"; "$1/wardrobe" "$2/wardrobe.png" "$2/pose-starts.png"' bash "$WORK/bin" "$EVID/ci-renders"
    logrun ci-07-placement-texture bash -c 'set -e; swiftc -parse-as-library Sources/PixelDuet/Desktop/DesktopPlacement.swift Tests/DesktopQA/PlacementProbe.swift -o "$1/placement"; "$1/placement"; swiftc -O -parse-as-library Sources/PixelDuet/Art/*.swift Tests/Art/TextureProbe.swift -o "$1/texture"; for i in 1 2 3; do "$1/texture"; done' bash "$WORK/bin"
    logrun ci-08-image-cache bash -c 'set -e; swiftc -O -parse-as-library Sources/PixelDuet/Art/*.swift Tests/Art/ImageCacheProbe.swift -o "$1/image-cache"; "$1/image-cache"' bash "$WORK/bin"
    logrun ci-09-color-relabel bash -c 'set -e; swiftc -O -parse-as-library Sources/PixelDuet/Desktop/PixelCanvas.swift Sources/PixelDuet/{Art,Runtime}/*.swift Tests/Art/PixelColorRelabelProbe.swift -o "$1/color-relabel-cache"; "$1/color-relabel-cache"' bash "$WORK/bin"
    ;;
  ci-desktop)
    cd "$WORK/candidate"
    logrun ci-10-desktop sh Tests/DesktopQA/run-mac.sh --duets --resume --input
    ;;
  benchmark)
    # Only the uninstrumented source variants are linked with the guarded target probe.
    python3 "$ROOT/verify-source-tree.py" "$WORK" "$EVID"
    for side in base head candidate; do
      logrun "build-timing-$side" compile "$WORK/$side" "$ROOT/native-prep/AppLoadProbe-guarded.swift" "$WORK/bin/timing-$side"
      shasum -a 256 "$WORK/bin/timing-$side" >> "$EVID/timing-binary-shas.txt"
    done
    for i in 1 2 3 4; do
      name="$(printf 'aa%02d-head' "$i")"
      native_run head "$WORK/bin/timing-head" "$EVID/active/$name"
      sleep 1
    done
    # ABBA pair order holds for ALL three projections. Same fresh processes, no duplicate trials.
    i=0
    for side in base head candidate candidate head base candidate head base base head candidate; do
      i=$((i+1))
      name="$(printf '%02d-%s' "$i" "$side")"
      native_run "$side" "$WORK/bin/timing-$side" "$EVID/active/$name"
      sleep 1
    done
    ;;
  diagnose)
    # These binaries are intentionally separate. Never use their cpuSeconds to score performance.
    python3 "$ROOT/verify-source-tree.py" "$WORK" "$EVID"
    for side in base head candidate; do
      dst="$WORK/diagnostic-$side"
      test ! -e "$dst"
      mkdir -p "$dst"
      cp -R "$WORK/$side/Sources" "$dst/Sources"
      cp "$ROOT/native-prep/$side/PetSpriteArt.swift" "$dst/Sources/PixelDuet/Art/PetSpriteArt.swift"
      cp "$ROOT/native-prep/$side/PixelCanvas.swift" "$dst/Sources/PixelDuet/Desktop/PixelCanvas.swift"
      cmp "$ROOT/native-prep/$side/PetSpriteArt.swift" "$dst/Sources/PixelDuet/Art/PetSpriteArt.swift"
      cmp "$ROOT/native-prep/$side/PixelCanvas.swift" "$dst/Sources/PixelDuet/Desktop/PixelCanvas.swift"
      logrun "build-attribution-$side" compile "$dst" "$ROOT/native-prep/AppLoadProbe-attribution.swift" "$WORK/bin/trace-$side"
      shasum -a 256 "$WORK/bin/trace-$side" >> "$EVID/diagnostic-binary-shas.txt"
      native_run "$side" "$WORK/bin/trace-$side" "$EVID/diagnostic/$side"
      sleep 1
    done
    ;;
  report)
    python3 "$ROOT/report.py" "$EVID" "$ROOT"
    ;;
  *)
    printf 'unknown mode: %s\n' "$MODE" >&2
    exit 2
    ;;
esac
