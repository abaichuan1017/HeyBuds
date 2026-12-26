# Releasing

Use Apple Silicon, Swift 6.4 and the macOS 27 SDK.

HeyBuds Classic 1.0 targets macOS 13–15 on Apple silicon and Intel. HeyBuds 2.0, HeySound Helper 1.0 and HeySpeaker 0.3 target macOS 26 or later on Apple silicon. Build each product from its matching revision.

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

Stage all four images locally. The three HeyBuds assets and the separate HeySpeaker asset have different release owners. The two README drafts and the GitHub release body should link to the exact four filenames, in the same order as the publication list below. Run the checks before signing.

```sh
python3 scripts/release_images.py "$STAGE" --notes "$STAGE/notes/RELEASE.md" \
  --speaker-notes "$STAGE/notes/SPEAKER.md" \
  --readme "$STAGE/notes/README.md" --readme "$STAGE/notes/README_EN.md"
python3 scripts/prepare-update.py --archive "$STAGE/HeyBuds-arm64.dmg" \
  --notes-file "$STAGE/notes/modern.txt" \
  --classic-archive "$STAGE/HeyBudsClassic-universal.dmg" \
  --classic-notes-file "$STAGE/notes/classic.txt" --preview "$STAGE/notes/preview.xml"
```

Review both languages, system ranges, architectures and download links. A preview checks the previous signed feed and leaves it intact. For publication, repeat the same command without `--preview` and its path to sign both archives and the feed. Keep the images unchanged. Build the source archive with `python3 scripts/package-source.py --require-binaries`.

Both editions use the same bundle identifier, update key and HTTPS feed. The signed feed has one entry per system range. Classic uses builds 32 through 999 from macOS 13.0 to 15.99.99 without an architecture restriction. Modern builds start at 1000 and require macOS 26 or later and [arm64 hardware](https://sparkle-project.org/documentation/publishing/#minimum-system-version-requirements). Only compatible Macs should move from Classic to the modern edition after a system upgrade. Verify archives by internal build number using `scripts/verify-update.swift` with `build:32` or `build:2000`.

For subsequent modern releases omit both Classic arguments. For Classic alone use `--classic-only --classic-archive IMAGE --notes-file NOTES`. Use `--previous-feed` for a separately fetched current signed feed. Keep the other track and its download URL intact. A new build with the same display version needs its own tag and `--release-tag`. The historical 0.6.8 build 31 DMG remains at GitHub release `0.6.9` with source tag `v0.6.8-build31`.

## Publication

For a GitHub prerelease, use a distinct version such as `0.6.1-beta.1` and increase `CFBundleVersion`. Keep `docs/appcast.xml` on the stable release: do not run `prepare-update.py` for a prerelease. Publish the matching tag and DMG with `gh release create --prerelease --latest=false`. Prerelease installations continue to use the stable update feed and receive a future stable release when its build number is higher.

Use this order in both HeyBuds READMEs and the release body. Upload the first three files to HeySound/HeyBuds v2.0. Link to the fourth file from its independent release in HeySound/HeySpeaker.

| Product | Source tag | Disk image | Build |
| --- | --- | --- | --- |
| HeyBuds 2.0 | `v2.0` | `HeyBuds-arm64.dmg` | 2000 |
| HeyBuds Classic 1.0 | `classic-v1.0` | `HeyBudsClassic-universal.dmg` | 32 |
| HeySound Helper 1.0 | `heysound-helper-v1.0` | `HeySoundHelper-arm64.dmg` | 1500 |
| HeySpeaker 0.3 | `v0.3` | `HeySpeaker-arm64.dmg` | 4 |

Each product has one machine-readable line in its own GitHub release body. Helper accepts only a matching stable version and a known profile compiled into the app. Coordinate profile changes with Helper and the feedback receiver. Never embed commands, external configuration URLs or device data in these markers.

HeySound/HeyBuds v2.0

```text
<!-- heysound:v1 {"product":"heybuds","version":"2.0","build":2000,"config":"buds-v1","asset":"HeyBuds-arm64.dmg"} -->
```

HeySound/HeySpeaker v0.3

```text
<!-- heysound:v1 {"product":"heyspeaker","version":"0.3","build":4,"config":"speaker-v1","asset":"HeySpeaker-arm64.dmg"} -->
```

Make each release Latest in its own repository. Keep the former repository location available for redirects. Confirm that both the prior and current raw feed URLs serve the same signed file. Use the original clients and their own feed addresses when testing the upgrade paths. Verify all four downloads and profiles before publishing the signed feed and README links. Only HeyBuds and Classic use this feed. Preserve all prior tags, releases and downloads.

Use workflow inputs `release_tag=v2.0` and `check_update_from=v1.4.2` on modern Macs. Select `release_tag=classic-v1.0` and `check_update_from=0.6.9` for the Classic source tag and its image on the shared release. The Classic route runs the original universal Sparkle framework in a native test host on Apple silicon and Intel. The old app itself was arm64-only. Intel users install Classic manually the first time. Also check older macOS versions and physical Bluetooth devices independently.

Use GitHub’s automatically generated “Source code (zip)” for the matching tag; do not upload a duplicate source ZIP. GitHub also provides a source tarball automatically. Source packages, manifests and checksums generated under `releases/` remain local verification outputs.

Release notes describe changes users can see. Keep test counts, build/signing/package-audit results, local paths and process details in private maintenance records. The workflow archives the images and source package but does not publish a release or access the signing key.

The source package includes pinned dependency metadata and required licenses. `AGENTS.md`, other local instructions, backups, captures, signing material and temporary previews are excluded. `audit-app.py` checks the bundled files, the pinned Sparkle framework, relative symlinks, catalog equivalence and disk-image contents.
