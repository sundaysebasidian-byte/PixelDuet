# Pixel Duet

![Pixel Duet: the orange companion and the lavender cat](Tests/Art/resting-pair.png)

Two pixel pets live on your Mac desktop. Hover over a pet to see Mac vitals,
or click it to change its action. Drag either pet to move the pair around the
desktop and between displays. Option-drag moves one pet within the pair's play
area; let go mid-motion to toss it, and it arcs, bounces and slides to a stop. The paw icon opens their menu.

- **48 solo moves per pet, 42 duets, 11 outfits.** Choose a move directly or set their
  activity to Balanced, Quiet, or Playful. Reduce Motion follows macOS and can
  also be enabled in the menu.
- **Mac vitals stay local.** CPU shows system-wide activity, memory estimates
  physical use, and battery comes from the Mac's internal battery. Missing
  readings aren't shown as zero.
- **Native desktop behavior.** SpriteKit handles movement. The vitals card
  uses system glass when available and native vibrancy otherwise.
- **Optional update checks.** The paw menu checks GitHub for new versions and
  can open the official release page. It never downloads or installs an update
  automatically. No account, telemetry, or Accessibility permission is required.
  See [how update checks work](docs/update-discovery.md).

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
