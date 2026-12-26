# Changelog

## 2.0 — 2026-12-27

- **HeyBuds** 新增默认关闭的健康功能，可查看近七天的听音时长和平均音量。部分耳机可试用颈椎健康功能。修复切换显示器后面板可能打不开的问题。
- **HeyBuds Classic** 为 macOS 13–15 提供 Apple Silicon 与 Intel 通用安装包，修复重新打开时面板偶尔停在屏幕左下角的问题。
- **HeySound Helper** 可分别验证耳机与音箱。随时跳过或停止，已验证的结果留在本机。预览后可免登录私下反馈。
- **[HeySpeaker 0.3](https://github.com/HeySound/HeySpeaker)** 现已独立发布。打开「适配与反馈」可查看助手保存的音箱测试结果、预览并私下发送反馈，或仅在本机导出。

- **HeyBuds** adds an optional Health page with seven days of listening time and average volume. Health is off by default. Selected headphones support experimental posture features. The panel also opens more reliably after switching displays.
- **HeyBuds Classic** provides one download for Apple silicon and Intel Macs running macOS 13–15. It fixes a panel that could reopen in the bottom-left corner.
- **HeySound Helper** checks headphones and speakers separately. Skip or stop at any time. Keep verified results on your Mac or review and send private feedback without an account.
- **[HeySpeaker 0.3](https://github.com/HeySound/HeySpeaker)** is now released separately. Open **Setup & feedback** to review speaker checks saved by Helper, preview a private report or export it locally.

## 1.4.2 — 2026-12-26

- 修复后台重新打开 HeyBuds 时，面板偶尔仍会停在屏幕左下角的问题。

- Fixed a remaining issue that could leave the panel in the bottom-left corner when reopening HeyBuds from the background.

## 1.4.1 — 2026-12-26

- 修复刚启动 HeyBuds 或从后台重新打开时，面板偶尔出现在屏幕左下角的问题。

- Fixed an issue where the panel could open in the bottom-left corner of the screen at launch or when reopening HeyBuds from the background.

## 1.4 — 2026-12-26

- 新增独立的 HeyBuds Helper。在设置中点「为我的设备适配…」，可测试连接、降噪、通透、关闭和双设备连接。支持跳过或随时停止，通过的功能会自动保存。
- 新增 29 条设备配置，补充多款耳机的电量、噪声控制、双连和音效。部分型号仅读取状态。
- 改善连接响应和同名设备识别，减少空闲时的定时唤醒。调整 REDMI Buds 8 Pro 空间音频状态读取。

- Download HeyBuds Helper from Settings → Set up my device… to test the connection, listening modes and optional multipoint. Skip a step or stop at any time. Verified features are saved automatically.
- Added 29 device profiles and expanded battery, noise, multipoint and sound controls. Some profiles are read-only.
- Improved connection handling and same-name device detection, reduced idle wakeups and revised spatial audio readings for REDMI Buds 8 Pro.

感谢反馈和复测 / Thanks for reporting and retesting [@naiheSH](https://github.com/naiheSH) · [#7](https://github.com/HeySound/HeyBuds/issues/7)

## 1.3.3 — 2026-12-21

- 修复 REDMI Buds 8 Pro 切换空间音频后可能误报「操作未确认」的问题。
- 改善关闭降噪后的状态显示。固件版本只显示耳机返回的有效读数，无有效版本时显示「—」。

- Fixed a false “action not confirmed” warning when switching spatial audio modes on REDMI Buds 8 Pro.
- HeyBuds now recognizes when noise cancellation is off even if the earbuds keep the previous strength. Firmware shows “—” when neither earbud reports a valid version.

感谢反馈和复测 / Thanks for reporting and retesting [@naiheSH](https://github.com/naiheSH) · [#6](https://github.com/HeySound/HeyBuds/issues/6) · [#7](https://github.com/HeySound/HeyBuds/issues/7) · [#8](https://github.com/HeySound/HeyBuds/issues/8)

## 1.3.2 — 2026-12-21

- 针对 REDMI Buds 8 Pro 音频已连接却无法使用控制功能的问题，调整了连接流程。即使 macOS 没有提供蓝牙连接标识，HeyBuds 也会查询耳机的控制服务。
- 「重试控制连接」只重试控制通道，保留正在播放的音频。

- HeyBuds now checks for the REDMI Buds 8 Pro control service even when macOS provides no Bluetooth connection handle.
- “Retry controls” retries the control channel without disconnecting audio.

感谢复测 / Thanks for retesting [@naiheSH](https://github.com/naiheSH) · [#6](https://github.com/HeySound/HeyBuds/issues/6)

## 1.3.1 — 2026-12-20

- 修复 REDMI Buds 8 Pro 音频已连接、控制通道却反复重试的问题。HeyBuds 会等待蓝牙连接就绪并重新查询控制服务。连接卡住时，自动重试会暂停，可点「重新连接耳机」恢复连接。重连会短暂中断音频。

- Fixed repeated attempts to connect to REDMI Buds 8 Pro controls while audio was already connected. HeyBuds now waits for the Bluetooth link and checks the control service again. If the connection stalls, automatic retries pause. Choose “Reconnect earbuds” to try again. Audio will briefly pause.

感谢反馈 / Thanks to [@naiheSH](https://github.com/naiheSH) · [#6](https://github.com/HeySound/HeyBuds/issues/6)

## 1.3 — 2026-12-14

- 应用图标沿用蓝底白色双耳设计，增加分层玻璃效果，适配深色和着色外观。菜单栏符号保持不变。
- 减少鼠标、手机等设备误触发的连接提醒。在设备菜单的「管理设备」中可显示遗漏的耳机、隐藏其他设备或恢复自动筛选。
- 新增 Xiaomi Buds 4 Pro 支持，可查看左右耳和充电盒电量，切换降噪强度、均衡器、空间音效与双设备连接。

- The blue and white earbuds now use a layered glass app icon with dark and tinted appearances. The menu bar symbol is unchanged.
- Fewer false connection alerts for mice and phones. Use Manage devices in the device menu to show missing headphones, hide other devices or restore automatic filtering.
- Added Xiaomi Buds 4 Pro support for earbud and case batteries, noise cancellation levels, EQ presets, spatial sound and dual connections.

感谢 / Thanks to [@shlllshlll](https://github.com/shlllshlll) · [#4](https://github.com/HeySound/HeyBuds/pull/4) · [#5](https://github.com/HeySound/HeyBuds/pull/5)

## 1.1 — 2026-12-13

- 面板前进和返回时，画面沿对应方向轻移。连续连接或断开耳机时，提醒依次出现，不再重叠。
- 菜单栏、连接提醒和低电量通知统一显示左右耳及充电盒电量。过期读数会自动隐藏。
- 切换降噪模式时可看到正在请求的选项，耳机确认后才更新选中状态。修复部分设备低音滑块与实际设置不一致、均衡器重置后曲线未归零的问题。
- 改进同名一加耳机的型号选择，补齐头部追踪图标。取消正在建立的控制连接时，不会中断系统音频。

- The panel slides in the direction you navigate. Connection and disconnection alerts appear in sequence without overlapping.
- The menu bar, connection pop-up and low-battery alerts use the same readings for each earbud and the case. Stale readings disappear automatically.
- Noise controls show the requested mode while waiting for the earbuds to confirm it. Fixed bass sliders that could show the wrong setting and EQ curves that stayed uneven after a reset.
- Improved model selection for OnePlus earbuds with the same name and restored the head-tracking icon. Canceling a pending connection to earbud controls keeps system audio playing.

## 1.0 — 2026-12-03

- HeyBuds 1.0 使用 macOS 原生液态玻璃按钮、降噪控件和连接弹窗，支持运行 macOS Tahoe 26 及后续版本的 Apple Silicon Mac。
- 设备下拉箭头移到名称左侧。macOS Sequoia、Sonoma 和 Ventura 可下载采用传统系统界面的 0.6.8。

- HeyBuds 1.0 uses native Liquid Glass for buttons, noise controls and connection pop-ups on Apple silicon Macs running macOS Tahoe 26 or later.
- The device menu arrow is now on the left of the device name. The classic 0.6.8 edition is available for macOS Sequoia, Sonoma and Ventura.

## 0.6.8 · build 31 — 2026-12-03

- 修复 macOS Ventura 和 Sonoma 上菜单栏、耳机电量面板与连接提醒可能缺少耳机或充电盒图标的问题，并补齐头部追踪选项的图标。此修订版仍显示为 0.6.8，构建号为 31。

- Fixes missing earbud and charging case icons in the menu bar, battery panel and connection pop-up on macOS Ventura and Sonoma. The head-tracking option also has a visible icon. This revision is HeyBuds 0.6.8, build 31.

## 0.6.8 — 2026-12-03

- 修复 macOS Sequoia 上蓝牙按钮的圆形背景贴近图标的问题，连接和断开时都保留清晰的间距。设备下拉箭头移到名称左侧。
- 传统界面使用 macOS 系统材质和标准控件，最低系统版本降至 macOS Ventura 13，适用于 Apple Silicon Mac。

- The Bluetooth button on macOS Sequoia now leaves room around its symbol in both connection states. The device menu arrow is on the left of the device name.
- The classic edition uses native macOS materials and controls and now targets Apple silicon Macs from macOS Ventura 13.

## 0.6.7 — 2026-12-03

- 取消设备列表的固定轮询。面板关闭且设备状态稳定时，每小时少约 120 次系统查询，大幅降低空闲开销，有助于省电。
- 启动、打开面板、唤醒及蓝牙或音频输出变化时自动刷新设备列表。设备下拉菜单的操作项只保留「蓝牙设置…」。

- The device list now refreshes without periodic polling. With the panel closed and devices idle, HeyBuds makes about 120 fewer system queries per hour, reducing idle overhead and helping save battery.
- The device list refreshes at launch, when opening the panel or waking the Mac, and when Bluetooth or audio output changes. Bluetooth Settings is the only action in the device menu.

## 0.6.6 — 2026-12-02

- macOS 已将声音切换到蓝牙耳机时，HeyBuds 会及时显示连接提醒，后台模式的菜单栏图标也会出现。
- 修复隐藏菜单栏图标或更换显示器后，连接提醒可能弹到屏幕外的问题。

- HeyBuds now shows the connection pop-up and restores the menu bar icon in background mode when macOS switches audio to your Bluetooth headphones.
- Connection pop-ups stay on screen after the menu bar icon is hidden or the display setup changes.

## 0.6.5 — 2026-12-01

- 主面板右上角用蓝牙图标显示连接状态，已连接为蓝色，未连接为黄色。设备名前的圆点已移除，左下角的齿轮打开 HeyBuds 设置。

- The Bluetooth button at the top right of the panel is blue when connected and yellow when disconnected. The status dot beside the device name has been removed. The gear at the bottom left opens HeyBuds settings.

## 0.6.4 — 2026-12-01

- 修复 Galaxy Buds 控制连接在单次状态刷新超时后断开的问题。HeyBuds 也能接收设置过程中耳机主动上报的状态。开启自动重连时，打开菜单会尝试恢复已连接耳机的控制通道。
- 改善自定义蓝牙名称下的型号识别。支持的 Sony 和 Bose 型号可读取设备标识，Nothing／CMF 可读取 Fast Pair 型号，MOMENTUM 4／5 可读取耳机返回的型号。感谢 BudsLink、ear-web 和 Budsy 项目的协议资料。
- OPPO 系列报告未知产品 ID 时，同品牌耳机的昵称也不会误开对应型号的设置。

- Galaxy Buds can report settings during a write. A missed status update leaves controls available, and opening the menu retries an offline control connection when automatic reconnection is enabled.
- Renamed headphones can be identified from Sony and Bose product IDs, Nothing/CMF Fast Pair model IDs, or the model reported by MOMENTUM 4/5. Thanks to BudsLink, ear-web and Budsy for protocol references.
- An OPPO-family device reporting an unknown product ID can no longer enable another model’s settings through its nickname.

## 0.6.3 — 2026-11-26

- 未适配的蓝牙耳机和音箱也会显示连接与断开提醒。弹窗使用系统蓝牙名称，macOS 提供可写音量时，可在弹窗或主面板调节该设备的输出音量。
- Galaxy Buds 优先使用耳机公布的型号标识。Buds4 Pro 提供该标识时，改成任意昵称也能识别。

- Bluetooth headphones and speakers without a device profile now show connection and disconnection pop-ups using their system name. Adjust the device’s output volume in the pop-up or main panel when macOS makes it available.
- Galaxy Buds now use the advertised model ID when available, so a Buds4 Pro that supplies its ID can be recognized under any nickname.

## 0.6.2 — 2026-11-25

- 耳机昵称与蓝牙服务识别的品牌冲突时，避免显示错误型号或启用不匹配的控制。清除手动型号后恢复自动识别结果。
- 设备设置复用按品牌排序的型号列表。蓝牙低功耗写入缓冲区满时，收到系统通知后再继续发送。
- 诊断文件仅保留最近 80 条事件。连接失败时记录传输方式和错误码，详细错误仍可在应用内查看。

- Respect the brand identified by the Bluetooth service when a nickname matches a different brand. Clearing a manual model restores automatic identification.
- Reuse the sorted model list in device settings. Resume Bluetooth LE writes when macOS signals that buffer space is available.
- Keep the latest 80 diagnostic events. Connection failures record the transport and error code, with the detailed message available in the app.

## 0.6.1 — 2026-11-18

- 正式版现支持 macOS 15 及以上的 Apple Silicon Mac。macOS 15 使用系统材质和按钮，macOS 26 及以上保留 Liquid Glass 界面。
- Mac 唤醒后重新扫描耳机，避免睡前的扫描结果触发错误的连接提示或重连。
- 华为耳机返回的多设备列表完整且一致时才更新显示，减少等待列表期间的后台唤醒。
- 扫描已配对设备时复用小米、Redmi 和 Soundcore 的型号别名，减少重复匹配的开销。

- The stable release now supports Apple Silicon Macs running macOS 15 or later. It uses system materials and buttons on macOS 15 and retains Liquid Glass on macOS 26 and later.
- Scan for earbuds again after the Mac wakes to prevent stale results from triggering connection alerts or reconnect attempts.
- Update the Huawei device list when all entries agree on the list size and have arrived. Waiting for the list now takes fewer background wakeups.
- Reuse the Xiaomi, Redmi and Soundcore model alias indexes to reduce the cost of identifying paired devices.

## 0.6.1-beta.2 — 2026-11-02

- 新增 Apple Silicon Mac 上的 macOS 15 支持，降噪、导航和操作按钮使用兼容样式，保留原有布局与功能。
- macOS 26+ 继续使用原有 Liquid Glass 界面；减少透明度和减少动态效果设置继续生效。
- 本版本为测试版，macOS 15 真机体验仍待验证与反馈，应用内更新继续使用正式版通道。

- Add macOS 15 support on Apple Silicon, with compatible noise-control, navigation and action-button styles and the existing layout and features.
- Retain the existing Liquid Glass interface on macOS 26+ and respect Reduce Transparency and Reduce Motion.
- This is a prerelease. Verification and feedback on physical Macs running macOS 15 are still pending; in-app updates remain on the stable channel.

## 0.6.0 — 2026-11-02

新增 16 款 Xiaomi / Redmi 的初步支持：10 款按型号开放降噪、EQ、手势等控制，6 款仅基础信息及电量；功能与连接限制见[小米支持范围](docs/XIAOMI_SUPPORT.md)。HeyBuds/macOS 实机兼容性待验证。

Initial support for 16 explicit Xiaomi / Redmi models: 10 model-specific control profiles and 6 read-only information/battery profiles. Hardware acceptance remains pending.

新增 39 款耳机的初步支持：Soundcore、MOMENTUM、JBL、HONOR，以及更多 Sony、Galaxy Buds、Bose QC35 和 Nothing/CMF 型号。按型号提供电量、降噪及有明确依据的音效/设备功能，详见[功能与限制](docs/DESKTOP_EXPANSION.md)。新增型号均待 HeyBuds/macOS 实机验证。

Initial support for 39 additional models across Soundcore, Sennheiser, JBL, HONOR, Sony, Samsung, Bose and Nothing/CMF. Features vary by model and firmware; hardware compatibility remains unverified.

- Soundcore 接入预设与自定义 EQ、部分型号双连；MOMENTUM 接入 EQ、佩戴检测与设备列表。
- M5 写入限定固件 6.21.5；WF-C700N 降噪写入限定 2.0.7。QC35 不显示通透，Ear (stick) 不显示降噪。
- JBL Wave Buds 2 接入电量；TUNE230NC/770NC 仅接入降噪控制，JBL EQ 尚未开放。

### 致谢 / Thanks

- **Xiaomi / Redmi**：[BudsLink](https://github.com/maniacx/BudsLink)、[MiBudsClient](https://github.com/CesurPolat/MiBudsClient)、[buds-ctl](https://github.com/LeoLee0812/buds-ctl)、[redmi-buds-bar](https://github.com/robin-liquidium/redmi-buds-bar)、[MiPods](https://github.com/JackWPP/MiPods)。
- **Soundcore**：[OpenSCQ30](https://github.com/Oppzippy/OpenSCQ30)。
- **Sennheiser**：[momentum4-control](https://github.com/Ariazonaa/momentum4-control)。
- **JBL**：[Omaphones](https://github.com/ncr/omarchy-headphones)、[JBL Control](https://github.com/AhmadRun/jbl-control)、[770NC Windows Controller](https://github.com/Xeo23/JBL-Tune-770NC-Windows-Controller)。
- **HONOR**：[OpenFreebuds](https://github.com/melianmiko/OpenFreebuds)。
- **Sony / Bose**：[SonyHeadphonesClient](https://github.com/mos9527/SonyHeadphonesClient)、[Sound Connect](https://github.com/aecca/sound-connect)、Omaphones。
- **Samsung**：[GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient)。
- **Nothing / CMF**：[ear-web](https://github.com/radiance-project/ear-web) 与 Omaphones（协议事实参考；未采用许可声明冲突的实现代码）。

## 0.5.0 — 2026-10-26

新增 16 款耳机的初步支持，保留原有型号与功能。所有新增型号的 HeyBuds/macOS 实机兼容性仍待验证；具体功能取决于型号、固件和设备响应。

Initial support for 16 additional models, retaining existing models and features. HeyBuds/macOS hardware compatibility for all new models remains unverified; available controls depend on the model, firmware and device responses.

- **Samsung Galaxy Buds2 / Buds2 Pro / Buds4 Pro**：电量、降噪和预设 EQ；Buds2/2 Pro 触控锁，Buds4 Pro 降噪强度。 Battery, noise control and preset EQ; touch lock on Buds2/2 Pro and ANC strength on Buds4 Pro.
- **Google Pixel Buds Pro / Pro 2**：电量、降噪和五组 EQ 预设。 Battery, noise control and five EQ presets.
- **Bose QuietComfort 45 / QuietComfort Ultra Headphones (2nd Gen) / QuietComfort Ultra Earbuds (2nd Gen)**：电量、Quiet / Aware 模式及设备可确认的降噪级别。 Battery, Quiet / Aware modes and device-confirmed cancellation levels.
- **Nothing Ear (a) / Headphone (1) / CMF Buds 2 / Buds Pro 2**：电量、降噪与通透；预设 EQ 按型号及设备响应开放。 Battery and noise control; preset EQ where supported by the model and device responses.
- **Sony WH-1000XM3 / WH-1000XM4 / WH-XB910N / ULT WEAR**：电量、降噪、通透和语音聚焦；ULT WEAR 暂无通透强度调节。 Battery, noise control and Focus on Voice; ambient-level adjustment is unavailable on ULT WEAR.

### 致谢 / Thanks

感谢以下项目分享对应型号的协议资料与实现参考。 Thanks to these projects for model-specific protocol documentation and implementation references:

- **Samsung**：[Budsy](https://github.com/vedatkilic/budsy)、[GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient)。
- **Google**：[PixelBudsMacOS](https://github.com/KashaMalaga/PixelBudsMacOS)、[pbpctrl](https://github.com/qzed/pbpctrl)。
- **Bose**：[bosectl](https://github.com/aaronsb/bosectl)、[bozo](https://github.com/NerdySouth/bozo)、[bosectl-android](https://github.com/depau/bosectl-android)。
- **Nothing / CMF**：[swift-nothing-ear](https://github.com/bestK1ngArthur/swift-nothing-ear)、[nothing-x-macos](https://github.com/nikiomori/nothing-x-macos)、[openNothing](https://github.com/Evergaster/openNothing)（协议事实参考 / protocol facts）。
- **Sony**：[SonyHeadphonesClient](https://github.com/mos9527/SonyHeadphonesClient)、[sonyctl](https://github.com/DaanHessen/sonyctl)（协议事实参考 / protocol facts）、[sony-ult-ctl](https://github.com/Leonard013/sony-ult-ctl)。


## 0.4.7 — 2026-10-25

- Add initial Sony WF-1000XM5, WH-1000XM5 and WH-CH720N support for battery, noise cancellation and ambient sound.
- Add ambient sound levels 1–20 and Focus on Voice for these Sony models. Real-device verification remains pending.
- Thanks to [SonyHeadphonesClient](https://github.com/mos9527/SonyHeadphonesClient), [SonyBridge](https://github.com/AmitRajput-Dev/SonyBridge), [HeadBridge](https://github.com/herenickname/HeadBridge) and [Sony Device Center](https://github.com/marconvcm/sony-device-center) for Sony protocol and model references.

## 0.4.6 — 2026-10-25

- Fix noise, equalizer and sound settings being reported as successful without a valid response from the earbuds.
- Prevent connection conflicts during consecutive controls and improve cancellation and reconnection reliability.
- Fix busy indicators after switching earbuds and close outdated EQ editors when the device disconnects or changes.
- Restrict manual model selection to compatible devices to prevent incorrect connections.
- Fix missing low-battery notifications when switching between different earbuds.

## 0.4.5 — 2026-10-22

- Make the connection pop-up more compact with less top spacing and balanced battery columns.
- Align the dismiss button with the header, add a subtle circular background and move battery-loading status into the connection line.

## 0.4.4 — 2026-10-22

- Fix the menu-bar panel covering native update windows when checking for updates.
- Place Reconnect automatically above Background mode in General settings.

## 0.4.3 — 2026-10-22

- Fix switches briefly turning dark or bright when opening Settings by removing the whole-panel page transition.

## 0.4.2 — 2026-10-22

- Use the native popover material for connection cards, synchronize their appearance and smooth the dark-mode edges.
- Use consistent system text sizing and regular weight for settings labels and selected values.
- Replace nested picker menus with native popup controls containing only choices and selection marks; remove duplicate headings.

## 0.4.1 — 2026-10-22

- Combine the Settings footer into one row: app name and compact license, GitHub, diagnostics and Quit at the far right.
- Show Alipay QR codes for ¥5 / ¥10 / ¥20 / ¥50 and any amount, selected directly in the coffee support popover.

## 0.4.0 — 2026-10-22

- Provide a DMG installer that opens directly and supports dragging HeyBuds to Applications.
- Download and install updates in a native macOS window, with progress, cancellation and restart.
- Make Settings more compact, merge the version into the update action and move diagnostics to the bottom right.
- Use a small GitHub footer icon and a separate coffee support entry with Alipay amounts of ¥5 / ¥10 / ¥20 / ¥50, direct links and sharing to a phone.

## 0.3.4 — 2026-10-22

- Use circular glass back buttons across secondary pages.
- Move setting explanations into clickable information buttons beside their labels, with hover help and accessible descriptions. Keep help available when the model selector is disabled.

## 0.3.3 — 2026-10-22

- Add manual update checking, the GitHub project link and a text-only donation link to Diagnostics.
- Compare stable release versions numerically, show update-check failures clearly and open downloads only at the user's request.

## 0.3.2 — 2026-10-22

- Add OPPO Enco X4 (`06EC10`) and its Enco Bohr alias from EncoDeck, with the model's noise modes, EQ presets, ten-band custom EQ and existing sound/device controls.
- Recognize X4 parent/child noise reports and require a Hi-Res-off readback before enabling spatial audio. X4 adaptive noise uses the parent button; individual adaptive levels are not exposed.
- Remove Apple / Beats catalogs and passive advertisement support; macOS provides their native integration.
- Set the minimum deployment target to macOS 26 and update both READMEs, placing disconnected and connection pop-up previews first.
- Keep local agent instructions out of Git tracking and source releases. Preserve the X4 source excerpt and GPL notice.

### Thanks

Thanks to [EncoDeck](https://github.com/TIANLI0/EncoDeck) and its contributors for publishing the OPPO Enco X4 model configuration and protocol tests used for this adaptation.

## 0.3.1 — 2026-10-22

- Show the menu bar entry before background catalog loading; create the panel on first use.
- Index model names and aliases once and reuse the catalog during discovery.
- Reduce background discovery wakeups and omit the idle loading indicator.
- Strip release symbols, losslessly compress the icon, compact runtime catalogs, exclude reference-only data and keep developer preview/check code in debug builds.
- Simplify bilingual READMEs, consolidate compatibility/release notes and verify exact app/ZIP contents in CI.

## 0.3.0 — 2026-10-17

- Rename EncoBar to **HeyBuds**, including the app, Swift package and modules, resources, diagnostics and `heybuds-probe`.
- Use `local.heybuds.app` and migrate recognized legacy preferences once, without replacing existing HeyBuds settings.
- Preserve the native interface and the six brand backends from 0.2.0.
- Prepare a public source archive, bilingual documentation, contribution and release guides, issue templates and GitHub Actions.

## 0.2.0 — 2026-10-17

- Add vivo / iQOO, Huawei, Xiaomi / Redmi, Edifier and read-only Apple / Beats backends alongside OPPO / OnePlus / realme.
- Import 226 catalog records, including model IDs and family rules. Keep hardware-validation claims separate from catalog and simulated-protocol coverage.
- Validate 61 automated tests before the rename.
