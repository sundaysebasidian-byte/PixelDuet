# Pixel Duet

Two tiny pixel pets for your Mac. An orange companion and a lavender cat
live at the bottom of the desktop. Click a pet to see its reaction and open
a small, translucent view of CPU, estimated memory use (not memory pressure), and battery state.

- Local by design: no account, network, telemetry upload or Accessibility access.
- Original pixel drawings, with distinct solo moves and paired choreography.
- Uses macOS native windowing and SpriteKit physics, with a lighter motion mode.
- The glass panel uses the system effect where available. On earlier versions it uses native vibrancy.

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
