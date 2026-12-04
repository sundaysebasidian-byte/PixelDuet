# Pixel sprite evidence

The reference shows two flat, front-facing desktop companions: warm rectangular body and short side arms, lilac body with squared ears and an upturned tail. This independent, grid-based drawing keeps that read. There is no screenshot crop, tracing file, reference image, commercial font or upstream art in the package. The source dimensions are 32×28 per sprite.

![Resting state at integer zoom](resting-pair.png)

![Contact sheet for both characters and all four phases](contact-sheet.png)

Forty-eight distinct actions per pet, four phases each. Idle uses two flat colors and transparent pixels; richer expressions and small accents only appear when performing an action. Low power flattens the body; heat lowers the ears and adds heat strokes; concentration changes gaze and brow. Newer moods add dizzy orbiting stars, steam, sweat drops, tears, a laugh, a question mark, cold breath and a proud shine. Reduced motion selects a fixed representative instant rather than cycling. Native textures are cached lazily and sampled without interpolation.

Regenerate and validate from the repository root:

    python3 Tests/Art/generate.py
    python3 Tests/Art/verify_art.py

The runtime has no Python/Pillow or image-file dependency. The checked-in screenshot-free contact sheets can be regenerated with Pillow: `python3 Tests/Art/verify_art.py --preview`. Tests verify that all 384 shipped frames decode exactly, each of ninety-six groups has phase variation, no frame escapes the vertical canvas, and resting geometry stays flat. Actual macOS integration/build checks and compositor behavior are separate gates.

The original twenty four-frame sequences for each character remain pixel-identical. The generated atlas compresses once offline, inflates once on first use, and reuses identical frames. To exercise native display pacing and texture loading without opening a window:

    swiftc -parse-as-library Sources/PixelDuet/{Art,Runtime}/*.swift Tests/Art/MotionProbe.swift -o /tmp/duet-motion-probe && /tmp/duet-motion-probe

To compare cold (uncached) native texture construction between releases, compile and run
`TextureProbe.swift` with all Swift files in `Sources/PixelDuet/Art/` using `swiftc -O -parse-as-library`.
The probe prints elapsed nanoseconds for 384 requested frames and a digest of their rendered bytes.
Run each sample in a new process and alternate old/new on the same machine; the timing
does not measure application launch, frame rate, or total CPU use.

## Wardrobe

![The original pair and all twenty optional accessories, rendered by SpriteKit](wardrobe.png)

The paw menu and either pet's context menu have a Wardrobe. Each pet remembers its own
selection; the original look is the default. Accessories attach to the animated body
rectangle, so a hat follows a jump and a scarf follows a bow. They use the same
pixel grid, input bounds, and pose effects as the original, with no extra sprites
to animate. A texture slot holds only its most recently requested style.

**Polar night:** the orange pet has pointed, faceted ice sails; the purple cat has
scalloped moon-moth wings. The wings sit behind the characters, leaving their ears,
tails, arms and expressions intact. **Record shop:** the orange pet wears copper
headphones and the cat pins a miniature midnight record to its chest. The four
original collections and the bare sprites remain available.

**Daisy and clover**, **chef**, **party** and **flight** add a second set of four: a
daisy crown or clover sprout, a chef's toque or gingham kerchief, a party hat or ribbon
bow, and flight goggles or a leather aviator cap.

Compile the standalone native probe on macOS to check every displayed variant and
recreate this contact sheet (no app install or live desktop interaction):

    swiftc -O -parse-as-library Sources/PixelDuet/Art/*.swift Tests/Art/WardrobeProbe.swift -o /tmp/pixel-duet-wardrobe
    /tmp/pixel-duet-wardrobe Tests/Art/wardrobe.png /tmp/pose-starts.png

The optional second image shows the first frame of all forty-eight actions with both
new sets on light and dark mattes. The probe checks all 4,224 outfit/pose frames,
the 32×28 nearest-neighbor textures, protected face pixels, click bounds, reduced
motion, and release of evicted idle textures. To capture the actual app canvas on
a Mac that already has screen capture permission, compile `Tests/DesktopQA/WindowProbe.swift`
with the app sources (excluding main.swift) and pass `--wardrobe-capture <existing-directory>`.
It changes only a new test preferences suite and captures only its own transparent window.
