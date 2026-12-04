# Enrolled Mac update channel (no Apple Developer ID)

The enrolled channel is for an app built from trusted source and installed locally once. It is not a notarized Mac distribution. It never tells the user to remove quarantine metadata, disable Gatekeeper, run with elevated privileges, or ignore an OS prompt. The regular ad-hoc preview remains independent and only opens release pages. The notarized public channel still requires Developer ID, Apple notarization, its own signing key and the normal distribution checks.

## Build and enroll a Mac

Use an existing dedicated Sparkle Ed25519 update key created and controlled by the maintainer. Only its public key file is supplied to this command. The build does not read a private key, cannot create a keychain item, rejects known test keys, and embeds the same public key in the executable and its sealed app metadata.

```sh
PIXEL_LOCAL_UPDATES=1 PIXEL_LOCAL_UPDATE_PUBLIC_KEY=/absolute/path/to/public.txt \
  bash Packaging/build.sh /absolute/path/to/unused-output
```

Install that locally built app once. Its bundle ID and preferences remain the same. On an enrolled app, the **Updates** menu checks the dedicated official HTTPS appcast, verifies both signed appcast and signed archive before notifying the user, and acts only on **Install and Restart**. Quitting ordinarily does not install anything. An already verified download can be installed offline in that running session; quitting discards the staged bytes and the next launch will recheck. A missing local-channel appcast is treated as no update, not a prompt to use the unsigned preview.

## Stage the next enrolled update

Build a larger version/build number with the same public key and compatible target architecture. Stage the appcast and exact archive using the pinned Sparkle tools; this does not publish or modify an account or system permissions:

```sh
PIXEL_LOCAL_UPDATE_PUBLIC_KEY=/absolute/path/to/public.txt \
PIXEL_LOCAL_SPARKLE_ACCOUNT=ALREADY_ENROLLED_ACCOUNT \
  bash Packaging/Updates/stage-local-appcast.sh \
  /local/output/Pixel-Duet-local-macOS.zip /sparkle/bin \
  /previous/signed/local-appcast.xml /new/staging-directory
```

Pass `--first-release` instead of the previous appcast only to initialize the enrolled channel. A separately authorized publication must put the exact ZIP on the official GitHub release tagged `vX.Y.Z`, verify it matches the staged bytes, then publish the byte-identical signed feed as `updates/local-appcast.xml` on `trunk`. Do not attach the enrolled ZIP as a replacement for the normal preview download, or put it on the notarized feed. Keep the private key in the dedicated signer. Replacing the trust root requires re-enrolling the local app, not editing its Info.plist.
