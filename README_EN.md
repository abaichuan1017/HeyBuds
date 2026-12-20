<div align="center">

<img src="docs/HeyBuds.png" alt="HeyBuds" width="112">

# HeyBuds

**Your earbuds, a click away.**

Check batteries, switch noise modes, tune your sound and manage connections from the Mac menu bar.

[简体中文](README.md) · [Supported models](docs/SUPPORTED_DEVICES.md) · [Changelog](CHANGELOG.md)

</div>

## Download

| Apple silicon build | Supported systems |
| --- | --- |
| **[Download HeyBuds 1.3.1](https://github.com/abaichuan1017/HeyBuds/releases/download/v1.3.1/HeyBuds-arm64.dmg)** | macOS 27 Golden Gate, 26 Tahoe |
| [Download HeyBuds 0.6.8](https://github.com/abaichuan1017/HeyBuds/releases/download/v0.6.8-build31/HeyBuds-arm64.dmg) | macOS 15 Sequoia, 14 Sonoma, 13 Ventura |

The classic edition still needs testing on Ventura and Sonoma.

<div align="center">
<table>
  <tr><th>Main panel</th><th>Advanced features</th></tr>
  <tr>
    <td valign="top"><img src="docs/images/home.jpg" alt="HeyBuds battery and noise controls" width="300"></td>
    <td valign="top"><img src="docs/images/advanced.jpg" alt="HeyBuds sound settings and advanced features" width="300"></td>
  </tr>
  <tr><th>Disconnected</th><th>Connection pop-up</th></tr>
  <tr>
    <td valign="top"><img src="docs/images/disconnected.jpg" alt="HeyBuds disconnected state" width="300"></td>
    <td valign="top"><img src="docs/images/connection-popup.jpg" alt="HeyBuds connection pop-up preview (sample battery levels)" width="300"></td>
  </tr>
</table>
</div>

## Compatibility

Native macOS interface in Chinese and English, with in-app updates via Sparkle. No telemetry.

| Device | Features |
| --- | --- |
| Supported headphones | Battery, noise control, EQ and other features depending on the model |
| Other Bluetooth headphones and speakers | Connection and disconnection pop-ups show the system Bluetooth name. Where macOS allows it, adjust volume in the connection pop-up or main panel. |

Supported models include select devices from OPPO / OnePlus / realme, vivo / iQOO, HUAWEI / HONOR, Xiaomi / Redmi, EDIFIER, Soundcore, Sennheiser, JBL, Samsung, Google, Bose, Nothing / CMF and Sony.

[Full model list](docs/SUPPORTED_DEVICES.md) · [Xiaomi and Redmi](docs/XIAOMI_SUPPORT.md) · [Features and limitations](docs/COMPATIBILITY.md) · [Validation](docs/VALIDATION.md)

## Install and use

1. Open the DMG for your version of macOS and drag HeyBuds to Applications.
2. Pair and connect your earbuds in Bluetooth settings. Open HeyBuds, allow Bluetooth access and select the device from the menu bar.

On first launch, you may need to choose **Open Anyway** in **System Settings → Privacy & Security**. [Apple’s instructions](https://support.apple.com/en-us/102445)

In the device menu, open Manage devices to show or hide paired devices, or Bluetooth Settings to pair new headphones.

## Development and feedback

Building requires Swift 6.4 and the macOS 27 SDK. [Build and contribute](CONTRIBUTING.md) · [Changelog](CHANGELOG.md) · [Report an issue](https://github.com/abaichuan1017/HeyBuds/issues)

## License and credits

Licensed under [GPL-3.0-or-later](LICENSE). [Acknowledgements](THIRD_PARTY_NOTICES.md)

HeyBuds is an independent community project, unaffiliated with the listed brands.
