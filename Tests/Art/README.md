# Pixel sprite evidence

The reference shows two flat, front-facing desktop companions: warm rectangular body and short side arms, lilac body with squared ears and an upturned tail. This independent, grid-based drawing keeps that read. There is no screenshot crop, tracing file, reference image, commercial font or upstream art in the package. The source dimensions are 32×28 per sprite.

![Resting state at integer zoom](resting-pair.png)

![Contact sheet for both characters and all four phases](contact-sheet.png)

Twenty stable actions per pet, four phases each. Idle uses two flat colors and transparent pixels; richer expressions and small accents only appear when performing an action. Low power flattens the body; heat lowers the ears and adds heat strokes; concentration changes gaze and brow. Reduced motion selects a fixed representative instant rather than cycling. Native textures are cached lazily and sampled without interpolation.

Regenerate and validate from the repository root:

    python3 Tests/Art/generate.py
    python3 Tests/Art/verify_art.py

The runtime has no Python/Pillow or image-file dependency. The checked-in screenshot-free contact sheets can be regenerated with Pillow: `python3 Tests/Art/verify_art.py --preview`. Tests verify that all 160 shipped frames decode exactly, each of forty groups has phase variation, no frame escapes the vertical canvas, and resting geometry stays flat. Actual macOS integration/build checks and compositor behavior are separate gates.
