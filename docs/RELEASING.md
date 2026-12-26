# Releasing

Use Apple Silicon, Swift 6.4 and the macOS 27 SDK.

The 0.6.8 classic source targets macOS 13 and uses the native Aqua interface. The 1.x source targets macOS 26 and uses Liquid Glass. Check out the matching release tag to build a particular edition.

The build script explicitly records the active SDK version when linking. Lowering the runtime target must not lower the linked SDK metadata and change the default interface behavior on macOS 26+.

```sh
python3 scripts/audit-source.py
swift test --no-parallel
bash scripts/build.sh
python3 scripts/audit-app.py
```

Keep `AppIdentity.version`, the versioned Helper URL, `CFBundleShortVersionString` in `scripts/build.sh` and the changelog aligned. Increase `CFBundleVersion` for every release. Forks must use their own update feed and signing key.

## Application icon

Use Xcode 27 to compile `scripts/icons/HeyBuds.icon` for distribution. The build includes the layered asset catalog and the matching static ICNS before code signing. CI requires the layered catalog. Check the default, dark and mono appearances in Icon Composer for both macOS 26 and 27.

With Command Line Tools alone, the build renders a static ICNS from the same SVG layers. To regenerate the README artwork, run `swift scripts/make-icon.swift .build/HeyBuds.iconset --export docs/HeyBuds.png`. The template symbol in the menu bar is independent.

## Signed updates

The application uses Sparkle's standard native interface and downloads the same DMG used for direct installation. Update checks start when the user requests them. Automatic checks, automatic installation and system-profile reporting are disabled by default. The HTTPS feed and each archive require Ed25519 signatures, and archive verification happens before extraction.

Initialize the signing account once with Sparkle's `bin/generate_keys --account HeyBuds-updates` and embed only its public key in `scripts/build.sh`. Keep the private key in the login Keychain, outside Git and archives.

For the in-app release notes, write the Chinese bullets first, leave a blank line, then write the English bullets. The script keeps each language together and starts the English text on a new line in Sparkle.

```sh
python3 scripts/prepare-update.py --notes-file release-notes.md
python3 scripts/package-source.py
```

`prepare-update.py` signs the already-built app archive and `docs/appcast.xml`. Do not rebuild or change the archive after signing it. Both editions use the same bundle identity, key and feed URL. The signed feed keeps one item per edition. Classic updates cover macOS 13 through 15. Modern updates start at macOS 26, with no upper bound. For an arm64-only modern app, the script reads the executable inside the DMG and adds [Sparkle’s Apple silicon requirement](https://sparkle-project.org/documentation/publishing/#minimum-system-version-requirements) before signing the feed. Keep modern builds at 1000 or above and classic builds below 1000 so an OS upgrade can also upgrade HeyBuds.

When releasing from a classic tag, pass the current signed feed from main using `--previous-feed` to preserve the modern item. Publish the tagged DMG before updating the live feed on main; mark only the modern edition as GitHub Latest.

For a revised build with the same display version, use an independent tag such as `v0.6.8-build31`. Pass this tag to both release scripts using `--release-tag`. Keep the original tag and archive available. The existing classic 0.6.8 build 31 archive is hosted under the GitHub tag `0.6.9`. Preserve its signed feed entry when publishing a modern release.

## Publication

For a GitHub prerelease, use a distinct version such as `0.6.1-beta.1` and increase `CFBundleVersion`. Keep `docs/appcast.xml` on the stable release: do not run `prepare-update.py` for a prerelease. Publish the matching tag and DMG with `gh release create --prerelease --latest=false`. Prerelease installations continue to use the stable update feed and receive a future stable release when its build number is higher.

Starting with 1.4, attach exactly two separate disk images to the same stable release, `dist/HeyBuds-arm64.dmg` and `dist/HeyBudsHelper-arm64.dmg`. Use the complete pair from the same Xcode build. The Helper has its own bundle ID and no Sparkle framework. Sign only the main DMG for the in-app feed. Retain the classic entry unchanged. The classic release and older versions have one DMG.

Check the public downloads against both build artifacts before publishing the updated feed and README links. The workflow inputs `release_tag` and `check_update_from` select the published images and the prior version for installation and update checks. The Helper link in Settings must match the published asset.

Use GitHub’s automatically generated “Source code (zip)” for the matching tag; do not upload a duplicate source ZIP. GitHub also provides a source tarball automatically. Source packages, manifests and checksums generated under `releases/` remain local verification outputs.

Release notes describe changes users can see. Keep test counts, build/signing/package-audit results, local paths and process details in private maintenance records. The workflow archives the images and source package but does not publish a release or access the signing key.

The source package includes pinned dependency metadata and required licenses. `AGENTS.md`, other local instructions, backups, captures, signing material and temporary previews are excluded. `audit-app.py` checks the bundled files, the pinned Sparkle framework, relative symlinks, catalog equivalence and disk-image contents.
