"""Fail-closed receipts for the ordinary hosted Windows QA job; never signs or releases."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import zipfile

PACKAGE = "pixelduet/windows"
# Preserve every 0.1.2 ordinary native test / subcase actually run on windows-2022
# (run 52896794512, job 163761770928). Newly listed top-level tests must run too.
REQUIRED = frozenset([
    "TestAutoplayRestMatchesOrdinaryTickSequence",
    "TestAutoplayRestLateAndEarlyWake",
    "TestAutoplayRestRefusesMutatedOrMovingScene",
    "TestAutoplayRestRefusesMutatedOrMovingScene/beat",
    "TestAutoplayRestRefusesMutatedOrMovingScene/fall",
    "TestAutoplayRestRefusesMutatedOrMovingScene/Infinite",
    "TestAutoplayRestRefusesMutatedOrMovingScene/quiet",
    "TestAutoplayRestRefusesMutatedOrMovingScene/reduced",
    "TestAutoplayRestRefusesMutatedOrMovingScene/saving",
    "TestAutoplayRestRefusesMutatedOrMovingScene/cooled-update",
    "TestAutoplayRestRefusesMutatedOrMovingScene/contact",
    "TestAutoplayRestRefusesMutatedOrMovingScene/glide",
    "TestAutoplayRestRefusesMutatedOrMovingScene/float",
    "TestAutoplayRestRefusesMutatedOrMovingScene/offstage",
    "TestAutoplayRestRefusesMutatedOrMovingScene/hold",
    "TestAllOwnedCyclePixels",
    "TestOwnedCycleMalformedAndRecovery",
    "TestOwnedCyclesIndependentConcurrentOwners",
    "TestFrameColorsEverySpriteAndInvalidation",
    "TestFrameColorsBoundedNoAllocationWarmOrCold",
    "TestCompleteCatalog",
    "TestAllMovementsReachable",
    "TestLongRunBoundedInteractive",
    "TestReducedMotionAndQuiet",
    "TestVitalHysteresis",
    "TestUpdatePinAndTamper",
    "TestPowerSaverSuppressesOnlyAutoplay",
    "TestWindowsStructureLayout",
    "TestNativeReadings",
    "TestAtomicUpgradeAndRollback",
    "TestRealChildFailureRestoresOriginalBytes",
    "TestRealChildFailureRestoresOriginalBytes/exit",
    "TestRealChildFailureRestoresOriginalBytes/hang",
    "TestInterruptedRecoveryNeverClobbersUnknownImage",
    "TestNextUpgradeReplacesExistingBackup",
    "TestPinnedVitalsDeadline",
    "TestPinnedRestOnlyStableOwnedCard",
    "TestPinnedRestPreservesOriginalAutoplayBound",
    "TestQuietParkMatchesRealTickFixedPoint",
    "TestQuietParkRetainsEveryAwakeCause",
    "TestQuietParkRetainsEveryAwakeCause/floating",
    "TestQuietParkRetainsEveryAwakeCause/glide",
    "TestQuietParkRetainsEveryAwakeCause/offstage",
    "TestQuietParkRetainsEveryAwakeCause/NaN",
    "TestQuietParkRetainsEveryAwakeCause/reduced-dirty-frame",
    "TestQuietParkRetainsEveryAwakeCause/autoplay",
    "TestQuietParkRetainsEveryAwakeCause/held",
    "TestQuietParkRetainsEveryAwakeCause/active-beat",
    "TestQuietParkRetainsEveryAwakeCause/falling",
    "TestQuietParkRetainsEveryAwakeCause/contact",
    "TestQuietParkRetainsEveryAwakeCause/Inf",
    "TestQuietVitalsKeepsExactlyTheExistingDeadline",
    "TestReducedBeatParkingMatchesOriginalTicks",
    "TestReducedBeatParkingRefusesChangedOrMovingState",
    "TestReducedBeatParkingRefusesChangedOrMovingState/invalid_location",
    "TestReducedBeatParkingRefusesChangedOrMovingState/held",
    "TestReducedBeatParkingRefusesChangedOrMovingState/moving",
    "TestReducedBeatParkingRefusesChangedOrMovingState/airborne",
    "TestReducedBeatParkingRefusesChangedOrMovingState/overlap",
    "TestReducedBeatParkingRefusesChangedOrMovingState/changed_deadline",
    "TestReducedBeatParkingRefusesChangedOrMovingState/enabled_motion",
    "TestReducedBeatParkingRefusesChangedOrMovingState/released/canceled_beat",
    "TestReducedBeatParkingRefusesChangedOrMovingState/incorrect_frame",
    "TestReducedBeatParkingRefusesChangedOrMovingState/unknown_deadline",
    "TestReducedBeatParkingRefusesChangedOrMovingState/removed_score"
])
TEST = re.compile(r"Test[A-Za-z0-9_]+")
FILES = {"PixelDuet.exe", "install.cmd", "recover.cmd", "LICENSE", "README.md"}
PNG_FILES = ("vitals.png", "orange.png", "cat.png", "orange-click.png")

def check(ok, message):
    if not ok:
        raise ValueError(message)

def sha(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest() if hasattr(hashlib, "file_digest") else hashlib.sha256(stream.read()).hexdigest()

def list_tests(text):
    names, pkg = [], []
    for raw in text.splitlines():
        line = raw.strip()
        if TEST.fullmatch(line):
            names.append(line)
        elif re.fullmatch(r"ok\s+" + re.escape(PACKAGE) + r"\s+.+", line):
            pkg.append(line)
        elif line:
            raise ValueError("unexpected native test-list line")
    check(len(pkg) == 1 and names and len(names) == len(set(names)), "missing/duplicate native test list")
    return set(names)

def native_tests(list_text, rows, required=REQUIRED):
    listed = list_tests(list_text)
    check({name.split("/", 1)[0] for name in required} <= listed, "historical top-level coverage missing")
    active, passed, package_started, package_passed = set(), set(), False, False
    for row in rows:
        check(isinstance(row, dict), "malformed native row")
        action, pkg, name = row.get("Action"), row.get("Package"), row.get("Test")
        if action == "build-output" and pkg is None:
            continue
        check(action not in {"fail", "skip", "build-fail"}, "native failure/skip")
        check(pkg == PACKAGE and action in {"start", "run", "pause", "cont", "output", "pass"}, "unexpected native row")
        if action == "start":
            check(not package_started and not name and not package_passed, "duplicate package start")
            package_started = True
            continue
        check(package_started and not package_passed, "native event outside package run")
        if action == "run":
            check(isinstance(name, str) and name.split("/", 1)[0] in listed
                  and name not in active and name not in passed, "unexpected/duplicate native test")
            # Go preserves slashes in a subtest's name; an immediate textual
            # parent need not be an emitted test. Require a live actual ancestor.
            check("/" not in name or any(name.startswith(parent + "/") for parent in active),
                  "native child without live ancestor")
            active.add(name)
        elif action == "pass":
            if name is None:
                check(not active and not package_passed, "premature package PASS")
                package_passed = True
            else:
                check(name in active and not any(other.startswith(name + "/") for other in active),
                      "native PASS without complete run")
                active.remove(name)
                passed.add(name)
        elif action in {"pause", "cont"}:
            check(name in active, "native scheduling event without run")
        # Output is never interpreted as a pass.
    check(package_started and package_passed and not active, "missing terminal native package PASS")
    check({name for name in passed if "/" not in name} == listed, "listed test did not pass")
    check(required <= passed, "historical subtest coverage missing")
    return {"package": PACKAGE, "topLevel": len(listed), "subtests": len(passed) - len(listed),
            "requiredPreserved": len(required), "passed": sorted(passed), "pass": True}

def package(dist):
    dist = Path(dist)
    archive = dist / "Pixel-Duet-Windows-x64.zip"
    with zipfile.ZipFile(archive) as z:
        names = z.namelist()
        check(len(names) == len(FILES) and set(names) == FILES and z.testzip() is None,
              "invalid candidate ZIP roster/CRC")
        entries = {}
        for name in sorted(FILES):
            current = dist / name
            member = z.read(name)
            digest = hashlib.sha256(member).hexdigest()
            check(len(member) > 0 and len(member) == current.stat().st_size and digest == sha(current),
                  "ZIP member does not match staged source: " + name)
            entries[name] = {"bytes": len(member), "sha256": digest}
    return {"archiveSHA256": sha(archive), "archiveBytes": archive.stat().st_size,
            "members": entries, "scope": "built candidate; no signing performed, installer or update network run", "pass": True}

def desktop(dist, evidence):
    evidence = Path(evidence)
    r = json.loads((evidence / "result.json").read_text(encoding="utf-8-sig"))
    check(r.get("Pass") is True and isinstance(r.get("ExecutableSHA256"), str) and
          r["ExecutableSHA256"].lower() == sha(Path(dist) / "PixelDuet.exe"), "owned native desktop receipt mismatch")
    check(r.get("Input") == "real cursor, button messages only to test-owned HWNDs" and
          r.get("Resume") == "simulated power notification, no machine sleep" and
          type(r.get("DPI")) is int and r["DPI"] > 0, "native desktop scope mismatch")
    images = {}
    for name in PNG_FILES:
        p = evidence / name
        with p.open("rb") as f:
            head = f.read(24)
        check(len(head) == 24 and head.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"), "missing native PNG: " + name)
        w, h = struct.unpack(">II", head[16:24])
        check(w > 0 and h > 0 and p.stat().st_size > 24, "empty native PNG: " + name)
        images[name] = {"width": w, "height": h, "sha256": sha(p)}
    check(images["orange.png"]["sha256"] != images["orange-click.png"]["sha256"], "click did not change native pixels")
    return {"exeSHA256": r["ExecutableSHA256"].lower(), "images": images,
            "input": r["Input"], "resume": r["Resume"], "dpi": r["DPI"], "pass": True}

def main():
    p = argparse.ArgumentParser()
    sp = p.add_subparsers(dest="command", required=True)
    ts = sp.add_parser("tests")
    ts.add_argument("listing", type=Path); ts.add_argument("raw", type=Path)
    pa = sp.add_parser("package"); pa.add_argument("dist", type=Path)
    de = sp.add_parser("desktop"); de.add_argument("dist", type=Path); de.add_argument("evidence", type=Path)
    for sub in (ts, pa, de):
        sub.add_argument("output", type=Path)
    a = p.parse_args()
    if a.command == "tests":
        rows = [json.loads(line) for line in a.raw.read_text(encoding="utf-8-sig").splitlines() if line.strip()]
        result = native_tests(a.listing.read_text(encoding="utf-8-sig"), rows)
        result.update(listSHA256=sha(a.listing), rawSHA256=sha(a.raw), nativeRows=len(rows))
    elif a.command == "package":
        result = package(a.dist)
    else:
        result = desktop(a.dist, a.evidence)
    # Refuse a stale receipt on the disposable runner.
    with a.output.open("x", encoding="utf-8") as f:
        json.dump(result, f, indent=2); f.write("\n")
    print(json.dumps(result, separators=(",", ":")))

if __name__ == "__main__":
    main()
