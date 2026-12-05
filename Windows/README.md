# Pixel Duet for Windows
Two small pixel companions for Windows 10/11 x64, based on Mac v0.1.9. No web runtime, administrator rights, cloud account or telemetry. The Mac app and its updater are separate.

Extract all files from the ZIP and double-click **install.cmd** to install in your user profile, create Start and Desktop shortcuts and launch. Or run **PixelDuet.exe** directly for a portable session (portable copies check but do not replace themselves). An unrecognized publisher warning is possible; do not disable Windows security features. Quit a running installation from the tray before manually replacing it.

- Click to change a move; hover to see Windows-wide CPU, physical memory and battery. Desktops without batteries show “No battery”; an unavailable reading isn't zero.
- Drag a pet to move the pair. **Alt + drag** moves one pet within the stage; release to toss. Move across monitors or use **Move to this display** in the menu.
- Right-click either pet, or open the tray icon with mouse or keyboard, to choose among 48 moves per pet, 42 shared performances and 11 looks for each. Choose Quiet/Balanced/Playful, reduce motion, hide the pets or pin the vitals card. Windows reduced motion and high contrast are respected.
- Under **Check for updates**, a newer signed Windows build is downloaded and verified before offering to install and relaunch. Weekly checks are opt-in. Key is pinned; update origin, platform, version, size and SHA-256 are checked. The production signing private key never leaves the Windows release device.
- If power was lost in the middle of an install, quit the app and run **recover.cmd** from the extracted download. It restores the recorded previous bytes; it refuses to replace a copy changed independently. No automatic login task is added.
- To remove: quit, delete the two Pixel Duet shortcuts and the PixelDuet folder in your local application data. The settings file lives there; save it before removal to keep preferences.

## Build and test
Use Python 3.10+ and Go 1.25 or newer on Windows x64, run `./build.ps1`. Use `-Python C:\path\to\python.exe` or `-Go C:\path\to\go.exe` for a toolchain outside PATH. No external packages or network access are needed to build. Resource generator `python Windows/tools/export.py` runs from repository source only; the build generates resources from the existing art and they are not checked in. Use `go test ./...` for portable physics/score/asset/update tests. Release tag namespace: `windows-vX.Y.Z`, Windows stable channel: `updates/windows-stable.json`. The tag and signed update envelope must agree. Windows user-specific acceptance includes real hover/drag, dual DPI, clean install and in-place update confirm/relaunch; a cross-build alone does not prove these.
