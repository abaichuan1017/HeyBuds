# Releasing

Use Apple Silicon, Swift 6.4 and the macOS 27 SDK:

The classic branch builds HeyBuds Classic for macOS 13–15. It keeps the HeyBuds.app filename, bundle ID, settings domain and Sparkle identity from build 31. The display name is HeyBuds Classic.

The build script explicitly records the active SDK version when linking. Lowering the runtime target must not lower the linked SDK metadata and change the default interface behavior on macOS 26+.

```sh
python3 scripts/audit-source.py
swift test --no-parallel
bash scripts/build.sh
python3 scripts/audit-app.py
```

Keep `AppIdentity.version`, `CFBundleShortVersionString` in `scripts/build.sh` and the changelog aligned. Increase `CFBundleVersion` for every release. Forks must use their own update feed and signing key.

## Packaging and updates

The Classic installer is `dist/HeyBudsClassic-universal.dmg`. Audit both slices of the executable, embedded framework and helpers. Test startup, reopening, Bluetooth, existing settings and updates on Intel and Apple silicon Macs running the target systems. Rosetta can check the Intel binaries during development. It cannot establish compatibility on Intel hardware.

Use `classic-v1.0` for the Classic 1.0 source tag. A shared release can host the installer under the modern release tag. For runtime checks set `release_tag` to the GitHub release containing the installer and `source_tag` to the corresponding Classic source tag. Keep the modern edition as GitHub Latest.

Prepare the shared signed feed on `main` using the audited, unchanged DMG. The feed in this branch is historical. Never publish it to clients. Preserve both editions in the live feed, with a signed payload for each. Restrict Classic to macOS 13.0 through 15.99.99 and builds 32–999. The modern edition starts at build 1000 and macOS 26, with an arm64 hardware requirement for Apple silicon builds. Verify that Apple silicon users can upgrade from Classic after an OS upgrade and that Intel Macs cannot receive arm64-only releases.

Run `python3 scripts/package-source.py` for a local source archive and checksums. GitHub creates public source archives from the source tag. Upload only the DMG for Classic.
