# HeySpeaker

This branch keeps the speaker application in its own Swift package. The repository root package and its update tooling belong to [HeyBuds](https://github.com/abaichuan1017/HeyBuds/tree/main). HeySpeaker links system frameworks only. Its identifier is `local.heyspeaker.app`. Preferences and manually marked output IDs stay in the app’s own local defaults.

## Build

From the repository root on Apple silicon with Swift 6.4, macOS 27 SDK and Python 3, run

```sh
swift test --package-path Speaker --no-parallel
bash Speaker/build.sh
python3 Speaker/tools/check.py dist/HeySpeaker-arm64.dmg --launch
```

The last command mounts the image read-only, verifies the bundle and opens the menu briefly in a logged-in macOS session. Avoid clicking outside the panel during this check. Omit `--launch` for a headless audit. The debug build renders offline previews with synthetic data.

```sh
swift build --package-path Speaker
"$(swift build --package-path Speaker --show-bin-path)/HeySpeaker" --render dist/preview -AppleLanguages '(en)'
```

## Device boundaries

- Core Audio supplies names, connection events and default output controls. A pin opts an output into alerts and never unlocks vendor commands.
- [EDIFIER](EDIFIER.md) and [Klipsch](LUMINA.md) have separate on-demand Bluetooth sessions. Only explicit user actions change hardware settings. Tests use simulated devices.
- Distribute `HeySpeaker-arm64.dmg` as a separate GitHub prerelease under a `heyspeaker-` tag. Leave Latest and the HeyBuds appcast unchanged.
