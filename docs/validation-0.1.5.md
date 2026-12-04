# Pixel Duet 0.1.5 validation

These are distinct debug or performance rounds against the 0.1.4 baseline, not
a count of test assertions. Remaining release gates are listed below.

| Rounds | Changes verified |
| --- | --- |
| 1–8 · Desktop | Reuse AppKit tracking areas; keep mouse-up/drag ownership with the originating pet; don't turn distant mouse-up into a click; recover a held pet if a Space change swallows release; use actual travel for corner fling; ignore stale accessibility presses when hidden; recheck pointer position before delayed hover; clear old vitals before wake restores the pinned card. |
| 9–17 · Motion | Keep score duration at low frame rate; allow a sliding pet to settle without snapping; clear suspended poses on hide; don't consume actions while invisible; restart repeated expressions at frame zero; freeze final-frame physics so the window hit area follows the pixels; refresh resting faces without animating extra frames; skip unchanged grounded sprite offset writes; defer hidden Reduce Motion texture changes until visible. |
| 18–23 · Mac vitals | Reject a reset CPU counter instead of reporting false activity; reject a stale CPU baseline; find a complete internal battery record after incomplete entries; don't turn a Boolean into 1% charge; don't resample immediately when the vitals panel closes; invalidate the battery sample cache on charge-estimate changes, with periodic fallback. |
| 24–29 · Updates | Accumulate downloads by bounded chunks; cancel only automatic work when the user disables it; preserve a verified ready package when an older or duplicate feed arrives; verify and parse the appcast once per successful prefetch; ignore malformed unrelated preview rows; reject invalid local release metadata before requesting a new archive signature. |
| 30 · Art | Expand sprite runs by pixel word with a bounds check. All 320 requested frames match the prior rendered pixel digest. |

An isolated Mac test saw the charging level naturally rise from 98% to 99%:
the old power-source-only notification didn't flag it, the broader notification
did, and the next candidate sample read 99%. This is not a claim that macOS
reports every percentage change without delay.

Component benchmarks on the same Mac showed roughly 14% lower cost for grounded
scene completion callbacks and a roughly 6% lower median for loading the full
cold texture catalogue; the texture benchmark varies run to run. The update
chunk change reduces local buffer work, not network latency. These are not
measurements of whole-app CPU, battery life, or startup.

## Reproduce

- Core logic: `bash Tests/run-clt-checks.sh`.
- Native window interaction: `bash Tests/DesktopQA/run-mac.sh --input --lifecycle`.
  `InputProbe.swift` adds malformed/synthetic drag and sleep edge cases; these
  tests do not automatically exercise every real display and macOS release.
- Native SpriteKit: `sh Tests/RuntimeQA/run-mac.sh`, the `MotionProbe.swift`
  command in [Tests/Art/README](../Tests/Art/README.md), and
  `python3 Tests/Art/verify_art.py`.
- Update verification and transfer: `bash Tests/UpdateQA/run.sh <Sparkle Framework parent>`.
  See [local update packaging](LOCAL-UPDATES.md). The standard preview and the
  separately enrolled update package are not Apple-notarized.
