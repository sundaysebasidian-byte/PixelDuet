#!/bin/bash
set -Eeuo pipefail
umask 077
ROOT="$(cd "$(dirname "$0")" && pwd -P)"
HEAD=46b0dd7e597a9da640fedfe6a253074e420aefbe
TREE=3a136b8e5aad6f938cafe3f918fd4e53b55508fb
WORK="${RUNNER_TEMP:?}/pixel-solver-diagnostic-work"
EVID="${RUNNER_TEMP:?}/pixel-solver-diagnostic-custody"
CHECKOUT="${GITHUB_WORKSPACE:?}"
test "${1:?mode}" = prepare -o "$1" = diagnose -o "$1" = report
if [[ "$1" == prepare ]]; then
    test ! -e "$WORK"
    mkdir -p "$WORK/bin" "$EVID/native"
    cd "$CHECKOUT"
    test "$(git rev-parse HEAD)" = "${GITHUB_SHA:?}"
    test "$(git rev-list --parents -n1 HEAD)" = "$GITHUB_SHA $HEAD"
    python3 "$ROOT/verify-overlay.py" "$CHECKOUT" "$ROOT" "$HEAD"
    test "$(git rev-parse "$HEAD^{tree}")" = "$TREE"
    git worktree add --detach "$WORK/head" "$HEAD"
    git worktree add --detach "$WORK/candidate" "$HEAD"
    (
        cd "$WORK/candidate"
        git apply --check "$ROOT/candidate.patch"
        git apply "$ROOT/candidate.patch"
        cmp Sources/PixelDuet/Runtime/DuetScene.swift "$ROOT/candidate/DuetScene.swift"
        test "$(git diff --name-only)" = Sources/PixelDuet/Runtime/DuetScene.swift
        git diff --check
        git apply --reverse --check "$ROOT/candidate.patch"
        git add Sources/PixelDuet/Runtime/DuetScene.swift
        git write-tree > "$EVID/candidate-tree.txt"
        test "$(cat "$EVID/candidate-tree.txt")" = "$(cat "$ROOT/candidate-tree.txt")"
        git diff --cached --binary > "$EVID/actual-candidate.patch"
    )
    python3 "$ROOT/verify-trees.py" "$ROOT" "$WORK" "$EVID"
    shasum -a 256 "$ROOT/manifest.json" "$ROOT/candidate.patch" "$ROOT/PixelSolverTrace.swift" "$ROOT/LifecycleProbe.swift" "$ROOT/source-pins.json" > "$EVID/input-shas.txt"
    printf '%s\n' "$HEAD" "$TREE" "$GITHUB_SHA" > "$EVID/identity.txt"
    uname -a > "$EVID/host.txt";sw_vers >> "$EVID/host.txt";swiftc --version >> "$EVID/host.txt"
    exit 0
fi
test -f "$EVID/identity.txt"
if [[ "$1" == report ]]; then
    python3 "$ROOT/report-diagnostic.py" "$EVID/native" | tee "$EVID/diagnostic-report.json"
    exit 0
fi
python3 "$ROOT/verify-trees.py" "$ROOT" "$WORK" "$EVID"
compile() {
    local side="$1" dst="$WORK/diagnostic-$1" status=0
    test ! -e "$dst"
    mkdir -p "$dst"
    cp -R "$WORK/$side/Sources" "$dst/Sources"
    python3 - "$ROOT" "$side" "$dst" "$EVID" <<'PY'
from pathlib import Path
import hashlib,json,sys
root,side,dst,evid=Path(sys.argv[1]),sys.argv[2],Path(sys.argv[3]),Path(sys.argv[4])
roster=json.loads((root/"instrumentation-receipt.json").read_text())[side]["paths"]
seen=set()
for p in (root/"instrumented"/side).rglob("*.swift"):
    n=p.relative_to(root/"instrumented"/side).as_posix()
    assert n.startswith("Sources/PixelDuet/") and n.removeprefix("Sources/PixelDuet/") in roster
    data=p.read_bytes();q=dst/n;assert q.is_file()and not q.is_symlink();q.write_bytes(data);seen.add(n.removeprefix("Sources/PixelDuet/"))
assert seen==set(roster) and len(seen)==8
pins={p.relative_to(dst).as_posix():hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted((dst/"Sources/PixelDuet").rglob("*.swift"))}
assert len(pins)==21 and set(pins)==set(json.loads((root/"source-pins.json").read_text()))
(evid/(side+"-instrumented-source-pins.json")).write_text(json.dumps(pins,indent=2,sort_keys=True)+"\n")
PY
    (
      cd "$dst"
      local files=()
      while IFS= read -r file; do files+=("$file"); done < <(find Sources/PixelDuet -name '*.swift' ! -name main.swift -print | LC_ALL=C sort)
      test "${#files[@]}" -eq 20
      swiftc -O -j 2 -target "$(uname -m)-apple-macosx14.0" -parse-as-library "${files[@]}" "$ROOT/PixelSolverTrace.swift" "$ROOT/LifecycleProbe.swift" -o "$WORK/bin/$side"
    ) > "$EVID/compile-$side.log" 2>&1 || status=$?
    printf '%s\n' "$status" > "$EVID/compile-$side.exit"
    test "$status" -eq 0
    shasum -a 256 "$WORK/bin/$side" >> "$EVID/compiled-binary-shas.txt"
}
compile head
compile candidate
native_run() {
    local label="$1" side="$2" mode="$3" app="$WORK/$1.app" status=0
    mkdir -p "$app/Contents/MacOS"
    cp "$WORK/bin/$side" "$app/Contents/MacOS/Probe"
    cmp "$WORK/bin/$side" "$app/Contents/MacOS/Probe"
    python3 - "$WORK/$side/Packaging/Info.plist" "$app/Contents/Info.plist" "$GITHUB_RUN_ID" "$label" <<'PY'
import plistlib,re,sys
from pathlib import Path
p,q,i,label=Path(sys.argv[1]),Path(sys.argv[2]),sys.argv[3],sys.argv[4]
assert re.fullmatch("[1-9][0-9]+",i) and re.fullmatch("[a-z0-9-]+",label)
d=plistlib.loads(p.read_bytes())
assert d["CFBundleIdentifier"]=="com.sebasidian.pixelduet" and d["CFBundleShortVersionString"]=="0.1.9"
d.update(CFBundleIdentifier="com.sebasidian.pixelduet.qa.solver."+i+"."+label,
         CFBundleExecutable="Probe",CFBundleDisplayName="PixelDuet QA",CFBundleName="PixelDuet QA")
assert "SUFeedURL" not in d
q.write_bytes(plistlib.dumps(d,sort_keys=True))
PY
    shasum -a 256 "$app/Contents/Info.plist" >> "$EVID/qa-bundle-plist-shas.txt"
    "$app/Contents/MacOS/Probe" "$mode" > "$EVID/native/$label.json" 2> "$EVID/native/$label.stderr" || status=$?
    printf '%s\n' "$status" > "$EVID/native/$label.exit"
    test "$status" -eq 0
    sleep 1
}
native_run 01-head-manual head manual
native_run 02-head-lifecycle head lifecycle
native_run 03-candidate-lifecycle candidate lifecycle
native_run 04-head-lifecycle head lifecycle
