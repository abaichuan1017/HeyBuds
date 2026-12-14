<div align="center">

<img src="docs/HeyBuds.png" alt="HeyBuds" width="112">

# HeyBuds

**你的耳机，随手可控。**

在 Mac 菜单栏查看电量、切换降噪和通透、调整音效与管理多设备连接。

[English](README_EN.md) · [支持型号](docs/SUPPORTED_DEVICES.md) · [更新记录](CHANGELOG.md)

</div>

## 下载

| Apple Silicon 版本 | 适用系统 |
| --- | --- |
| **[下载 HeyBuds 1.3](https://github.com/abaichuan1017/HeyBuds/releases/download/v1.3/HeyBuds-arm64.dmg)** | macOS 27 Golden Gate、26 Tahoe |
| [下载 HeyBuds 0.6.8](https://github.com/abaichuan1017/HeyBuds/releases/download/v0.6.8-build31/HeyBuds-arm64.dmg) | macOS 15 Sequoia、14 Sonoma、13 Ventura |

<div align="center">
<table>
  <tr><th>主面板</th><th>高级功能</th></tr>
  <tr>
    <td valign="top"><img src="docs/images/home.jpg" alt="HeyBuds 电量与降噪面板" width="300"></td>
    <td valign="top"><img src="docs/images/advanced.jpg" alt="HeyBuds 音效与高级功能" width="300"></td>
  </tr>
  <tr><th>未连接</th><th>连接弹窗</th></tr>
  <tr>
    <td valign="top"><img src="docs/images/disconnected.jpg" alt="HeyBuds 未连接状态" width="300"></td>
    <td valign="top"><img src="docs/images/connection-popup.jpg" alt="HeyBuds 连接弹窗预览（示例电量）" width="300"></td>
  </tr>
</table>
</div>

## 支持范围

| 设备 | 型号 | 功能 |
| --- | --- | --- |
| 已适配耳机 | [OPPO 系列](docs/SUPPORTED_DEVICES.md#oppo) · [vivo 系列](docs/SUPPORTED_DEVICES.md#vivo)<br>[华为](docs/SUPPORTED_DEVICES.md#huawei) · [荣耀](docs/SUPPORTED_DEVICES.md#honor) · [小米系列](docs/SUPPORTED_DEVICES.md#xiaomi--redmi)<br>[漫步者](docs/SUPPORTED_DEVICES.md#edifier) · [声阔](docs/SUPPORTED_DEVICES.md#soundcore) · [森海塞尔](docs/SUPPORTED_DEVICES.md#sennheiser)<br>[JBL](docs/SUPPORTED_DEVICES.md#jbl) · [三星](docs/SUPPORTED_DEVICES.md#samsung) · [Google](docs/SUPPORTED_DEVICES.md#google) · [Bose](docs/SUPPORTED_DEVICES.md#bose)<br>[Nothing / CMF](docs/SUPPORTED_DEVICES.md#nothing--cmf) · [Sony](docs/SUPPORTED_DEVICES.md#sony) | 连接弹窗、音量调节、<br>电量、降噪、EQ 等功能 |
| 未适配的音频设备 | 其他蓝牙耳机和音箱 | 连接弹窗、音量调节 |

[完整型号清单](docs/SUPPORTED_DEVICES.md) · [小米与 Redmi](docs/XIAOMI_SUPPORT.md) · [功能与限制](docs/COMPATIBILITY.md) · [验证记录](docs/VALIDATION.md)

## 安装与使用

1. 打开对应系统版本的 DMG，将 HeyBuds 拖入「应用程序」。
2. 在系统蓝牙设置中配对并连接耳机。打开 HeyBuds，允许蓝牙访问后从菜单栏选择设备。

首次打开 HeyBuds 时，可能需要在「系统设置 → 隐私与安全性」中点击「仍要打开」。[Apple 说明](https://support.apple.com/zh-cn/102445)

在设备菜单中打开「管理设备…」可显示或隐藏已配对的设备。要配对新耳机，请打开「蓝牙设置…」。

## 开发与反馈

构建需要 Swift 6.4 和 macOS 27 SDK。[构建与贡献](CONTRIBUTING.md) · [更新记录](CHANGELOG.md) · [反馈问题](https://github.com/abaichuan1017/HeyBuds/issues)

## 许可与致谢

采用 [GPL-3.0-or-later](LICENSE) 许可。[致谢](THIRD_PARTY_NOTICES.md)

HeyBuds 是独立社区项目，与所列品牌无隶属关系。
