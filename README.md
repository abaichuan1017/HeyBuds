<p align="center"><img src="docs/HeyBuds.png" alt="HeyBuds" width="112"></p>
<h1 align="center">HeyBuds</h1>
<p align="center"><strong>你的耳机，随手可控。</strong></p>
<p align="center">在 Mac 菜单栏查看电量、切换降噪和通透、调整音效与管理多设备连接。</p>
<p align="center"><a href="README_EN.md">English</a> · <a href="docs/SUPPORTED_DEVICES.md">支持型号</a> · <a href="CHANGELOG.md">更新记录</a></p>

## 下载（Apple Silicon）

<table width="100%">
  <tr><th width="700">适用系统</th><th width="380">版本</th></tr>
  <tr>
    <td align="center">macOS 27 Golden Gate、26 Tahoe</td>
    <td align="center"><strong><a href="https://github.com/abaichuan1017/HeyBuds/releases/download/v1.3/HeyBuds-arm64.dmg">HeyBuds 1.3</a></strong></td>
  </tr>
  <tr>
    <td align="center">macOS 15 Sequoia、14 Sonoma、13 Ventura</td>
    <td align="center"><a href="https://github.com/abaichuan1017/HeyBuds/releases/download/v0.6.8-build31/HeyBuds-arm64.dmg">HeyBuds 0.6.8</a></td>
  </tr>
</table>

<table width="100%">
  <tr>
    <th width="460">主面板</th>
    <th width="345">高级功能</th>
    <th width="275">未连接</th>
  </tr>
  <tr>
    <td rowspan="5" align="center"><img src="docs/images/home.jpg" alt="HeyBuds 电量与降噪面板" width="100%"></td>
    <td rowspan="5" align="center"><img src="docs/images/advanced.jpg" alt="HeyBuds 音效与高级功能" width="100%"></td>
    <td align="center"><img src="docs/images/disconnected.jpg" alt="HeyBuds 未连接状态" width="100%"></td>
  </tr>
  <tr><th>连接弹窗</th></tr>
  <tr><td align="center"><img src="docs/images/connection-popup.jpg" alt="HeyBuds 连接弹窗预览（示例电量）" width="100%"></td></tr>
  <tr><th>已连接</th></tr>
  <tr><td align="center"><img src="docs/images/connected.jpg" alt="HeyBuds 已连接耳机的音量调节面板（示例设备）" width="100%"></td></tr>
</table>

## 支持范围

<table width="100%">
  <tr>
    <th width="290">设备</th>
    <th width="420">型号</th>
    <th width="370">功能</th>
  </tr>
  <tr>
    <td>已适配耳机</td>
    <td>
      <a href="docs/SUPPORTED_DEVICES.md#oppo">OPPO 系列</a> · <a href="docs/SUPPORTED_DEVICES.md#vivo">vivo 系列</a><br>
      <a href="docs/SUPPORTED_DEVICES.md#huawei">华为</a> · <a href="docs/SUPPORTED_DEVICES.md#honor">荣耀</a> · <a href="docs/SUPPORTED_DEVICES.md#xiaomi--redmi">小米系列</a><br>
      <a href="docs/SUPPORTED_DEVICES.md#edifier">漫步者</a> · <a href="docs/SUPPORTED_DEVICES.md#soundcore">声阔</a> · <a href="docs/SUPPORTED_DEVICES.md#sennheiser">森海塞尔</a><br>
      <a href="docs/SUPPORTED_DEVICES.md#jbl">JBL</a> · <a href="docs/SUPPORTED_DEVICES.md#samsung">三星</a> · <a href="docs/SUPPORTED_DEVICES.md#google">Google</a> · <a href="docs/SUPPORTED_DEVICES.md#bose">Bose</a><br>
      <a href="docs/SUPPORTED_DEVICES.md#nothing--cmf">Nothing / CMF</a> · <a href="docs/SUPPORTED_DEVICES.md#sony">Sony</a>
    </td>
    <td>连接弹窗、音量调节、<br>电量、降噪、EQ 等功能</td>
  </tr>
  <tr>
    <td>未适配的音频设备</td>
    <td>其他蓝牙耳机和音箱</td>
    <td>连接弹窗、音量调节</td>
  </tr>
</table>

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
