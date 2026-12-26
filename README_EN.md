<div align="center">

<img src="docs/HeyBuds.png" alt="HeyBuds" width="112">

# HeyBuds Classic

**Your earbuds, a click away.**

A lightweight, native macOS menu bar companion

[简体中文](README.md) · [Full model list](docs/SUPPORTED_DEVICES.md)

</div>

Check battery levels, switch noise modes, adjust sound and manage connected devices. Available in Chinese and English. Uses a native interface and Sparkle for in-app updates. No telemetry.

## Download

This branch builds **HeyBuds Classic 1.0** for macOS 13–15. One disk image contains Apple silicon and Intel builds. Verification on these systems and physical Intel Macs is pending. The app keeps the filename `HeyBuds.app` for existing settings and in-app updates.

[Stable downloads for all products](https://github.com/abaichuan1017/HeyBuds/blob/main/README_EN.md) · [Previous HeyBuds 0.6.8 · Build 31 (Apple silicon)](https://github.com/abaichuan1017/HeyBuds/releases/download/0.6.9/HeyBuds-arm64.dmg)

<table>
  <tr><th>Disconnected</th><th>Connection pop-up</th></tr>
  <tr>
    <td valign="top"><img src="docs/images/disconnected.jpg" alt="HeyBuds disconnected state" width="300"></td>
    <td valign="top"><img src="docs/images/connection-popup.jpg" alt="HeyBuds connection pop-up preview (sample battery levels)" width="300"></td>
  </tr>
  <tr><th>Main panel</th><th>Advanced features</th></tr>
  <tr>
    <td valign="top"><img src="docs/images/home.jpg" alt="HeyBuds battery and noise controls" width="300"></td>
    <td valign="top"><img src="docs/images/advanced.jpg" alt="HeyBuds sound settings and advanced features" width="300"></td>
  </tr>
</table>

## Compatibility

| Device | Features |
| --- | --- |
| Supported headphones | Battery, noise control, EQ and other features depending on the model |
| Other Bluetooth headphones and speakers | Connection and disconnection pop-ups show the system Bluetooth name. Where macOS allows it, adjust volume in the connection pop-up or main panel. |

Supported models include select devices from OPPO / OnePlus / realme, vivo / iQOO, HUAWEI / HONOR, Xiaomi / Redmi, EDIFIER, Soundcore, Sennheiser, JBL, Samsung, Google, Bose, Nothing / CMF and Sony.

[Full model list](docs/SUPPORTED_DEVICES.md) · [Features and limitations](docs/COMPATIBILITY.md) · [Validation](docs/VALIDATION.md)

## Install and use

1. Open the DMG for your version of macOS and drag HeyBuds to Applications.
2. Pair and connect your earbuds in Bluetooth settings. Open HeyBuds, allow Bluetooth access and select the device from the menu bar.

On first launch, you may need to choose **Open Anyway** in **System Settings → Privacy & Security**. [Apple’s instructions](https://support.apple.com/en-us/102445)

HeyBuds updates its device list when your earbuds connect. To pair a device, open Bluetooth Settings from the device menu.

## Development and feedback

Building requires Swift 6.4 and the macOS 27 SDK. [Build and contribute](CONTRIBUTING.md) · [Changelog](CHANGELOG.md) · [Report an issue](https://github.com/abaichuan1017/HeyBuds/issues)

## License and credits

Licensed under [GPL-3.0-or-later](LICENSE). [Acknowledgements](THIRD_PARTY_NOTICES.md)

HeyBuds is an independent community project, unaffiliated with the listed brands.
