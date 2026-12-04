# Pixel Duet

![Pixel Duet: the orange companion and the lavender cat](Tests/Art/resting-pair.png)

Two pixel pets live on your Mac desktop. Click either pet to see a reaction
and open the translucent Mac vitals card. Drag a pet to move it, or Option-drag
to move both to another part of the desktop. The paw icon opens their menu.

- **40 solo moves per pet, 36 duets.** Pick a move from the menu or let them
  move on their own. Reduce Motion is available in the menu and follows macOS.
- **Mac vitals stay local.** CPU is system-wide busy time over a sample window.
  Memory is a physical-use estimate, not memory pressure. Battery uses the
  Mac's internal battery reading. Unavailable readings are not shown as zero.
- **Native desktop behavior.** SpriteKit handles movement. The vitals card
  uses system glass when available and native vibrancy otherwise.
- No account, network requests, telemetry upload or Accessibility permission.

[Download the Apple Silicon preview](https://github.com/sundaysebasidian-byte/PixelDuet/releases)
for macOS 14 or later. The preview is ad-hoc signed and not notarized.
If you prefer not to install it, build from source below.

## Build a local copy

On macOS 14 or newer with the Swift command line tools:

```sh
./Packaging/build.sh
```

The default local build targets the architecture of the Mac doing the build.
Set `PIXEL_UNIVERSAL=1` if both macOS toolchains are present and you need a universal build.

The local build uses an ad-hoc signature unless a Developer ID is explicitly
configured. Ad-hoc signing is not notarization. A public distribution should be
signed with Developer ID and notarized, or distributed with clear status and a
source build. No instructions require disabling Gatekeeper.

The two pixel pets are new drawings, not official mascots or an affiliated product.

The original source and assets in this repository are distributed under [MIT](LICENSE).
