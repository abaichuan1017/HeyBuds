<p align="center"><img src="Speaker/images/HeySpeaker.png" alt="HeySpeaker" width="112"></p>
<h1 align="center">HeySpeaker</h1>
<p align="center">从 Mac 菜单栏切换声音输出、调整音量，控制音箱输入源和灯光。</p>
<p align="center"><strong><a href="https://github.com/abaichuan1017/HeyBuds/releases/download/heyspeaker-v0.1-beta.1/HeySpeaker-arm64.dmg">下载 HeySpeaker 0.1 Beta 1</a></strong> · Apple Silicon · macOS 26 及以上</p>
<p align="center"><a href="README_EN.md">English</a> · <a href="https://github.com/abaichuan1017/HeyBuds/releases/tag/heyspeaker-v0.1-beta.1">预发布说明</a> · <a href="https://github.com/abaichuan1017/HeyBuds/tree/main">HeyBuds 耳机版</a></p>

<p align="center">
<img src="Speaker/images/zh-Hans-home.png" width="340" alt="Mac 声音输出和音箱控制">
<img src="Speaker/images/zh-Hans-alerts.png" width="340" alt="状态栏与音箱连接、断开、音量和静音弹窗">
</p>

## 开始使用

打开 DMG，把 **HeySpeaker** 拖到「应用程序」，打开后点击菜单栏的音箱图标。它可与 HeyBuds 同时运行，单独保存偏好。此测试版使用本地签名，未经 Apple 公证，首次启动可能被系统拦截。[Apple 说明](https://support.apple.com/zh-cn/102445)

- **Mac 声音输出**列出系统当前可用的输出。先在系统里连接音箱，再点设备名切换默认输出。音量和静音取决于驱动支持，固定音量设备请用实体旋钮。
- 系统识别为扬声器的输出会有连接、断开和音量提醒。其他输出可用图钉标为音箱。右上角「…」里可分别关闭两类提醒。
- **音箱控制**用于切换音箱本身的输入。选择对应型号，点「查找音箱」，允许蓝牙访问后选中设备。即使用 USB 或 AUX 播放，控制仍需要音箱的蓝牙低功耗服务。切换可能中断播放，等待读回结果再关闭面板。

## 实验性硬件控制

| 型号 | 音箱输入 | 灯光 |
|---|---|---|
| [漫步者 M60](Speaker/EDIFIER.md) | 蓝牙、USB、AUX | 智能背光时长和感应灵敏度，无 RGB 调色 |
| [漫步者 M90](Speaker/EDIFIER.md) | 蓝牙、USB、HDMI、光纤、AUX | 暂未提供 |
| [Klipsch ProMedia Lumina 2.1](Speaker/LUMINA.md) | 蓝牙、模拟、PC（USB-C）、USB | 常亮、呼吸、彩虹、极光、音乐律动和关闭，常亮与呼吸可选六色 |

<p align="center">
<img src="Speaker/images/zh-Hans-edifier.png" width="340" alt="M60 背光设置">
<img src="Speaker/images/zh-Hans-lumina-dark.png" width="340" alt="Lumina 灯效和颜色">
</p>

以上图片使用模拟设备。协议按社区公开记录独立实现，已做模拟验证，尚未用上述音箱实机验证。漫步者切换输入后约 3 秒重新查询。Lumina 仅开放型号 1073451、固件 1.0.1，连接前请退出手机控制应用。回读可能滞后，请以音箱实际表现为准。

仅在点击查找时短时扫描，离开控制页即释放蓝牙控制连接。音乐律动由音箱执行。应用不采集屏幕、不分析音频、不上传数据，也不使用 HeyBuds 的更新源。

## 开发与反馈

[独立构建与测试](Speaker/README.md) · [反馈问题](https://github.com/abaichuan1017/HeyBuds/issues)

采用 [GPL-3.0-or-later](LICENSE) 许可。感谢 [kralonur](Speaker/EDIFIER.md) 和 [idlivada](Speaker/LUMINA.md) 公开协议记录。[HeyBuds 项目致谢](THIRD_PARTY_NOTICES.md)

HeySpeaker 和 HeyBuds 均为独立社区项目，与所列品牌无隶属关系。
