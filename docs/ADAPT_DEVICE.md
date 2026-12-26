# 为我的设备适配

[English](#english) · [型号清单](SUPPORTED_DEVICES.md) · [返回首页](../README.md)

**[下载 HeyBuds Helper](https://github.com/abaichuan1017/HeyBuds/releases/download/v1.4.2/HeyBudsHelper-arm64.dmg)** · [下载 HeyBuds 1.4.2](https://github.com/abaichuan1017/HeyBuds/releases/download/v1.4.2/HeyBuds-arm64.dmg)

在 Apple Silicon Mac 上使用 macOS 26 或更新版本。日常使用只需 HeyBuds。想为未收录的耳机添加控制时，打开 HeyBuds 设置，点「为我的设备适配…」即可下载独立的 Helper。把两个应用分别拖入「应用程序」。已安装 1.3 或更早版本的用户请先更新主程序，旧版无法读取本机适配。

## 测试连接

1. 在 macOS 蓝牙设置中连接耳机，打开 HeyBuds Helper，允许蓝牙访问。若附近有同名设备，先断开其他同名设备。
2. 在左上角选择这副耳机，点「测试连接」。Helper 会读取可用状态。此时不会切换听音模式。测试期间 HeyBuds 暂停控制，音频连接保持不变。
3. 展开「蓝牙状态」查看电量、固件和可读取的设置。若要继续查找，点「检查其他蓝牙服务」。已有内置支持的型号可以核对现有功能，测试不会覆盖内置适配。

## 添加控制

- **降噪、通透与关闭**　用耳机按键或官方 App 切到关闭，在 Helper 选中「关闭」并记录。再切到降噪，选中「降噪」并记录。没有关闭档时可改用通透。Helper 需要读到两种不同的模式。
- **测试与恢复**　点「测试切到关闭」等提示按钮，听一下实际效果，再点「恢复到…」。两步都会改变耳机设置。只有切换和恢复后的读数均与预期一致，才会保存这一对模式。点「继续添加通透」可再验证第三个模式。
- **双设备连接**　看到这项时，可点「读取开关」后测试切换并恢复，也可以点「跳过此项」。关闭双连可能断开另一台设备，恢复后可能需要手动重连。
- **其他设置**　根据设备响应，可测试部分 EQ、空间音频或游戏模式等。测试静音前请暂停播放。

**随时可以点「停止适配」。** 通过的项目已逐项保存在这台 Mac 上。回到 HeyBuds，选中同一副耳机即可使用。以后打开 Helper 还能继续验证或移除配置。如果在切换后、恢复前停止，请用耳机按键或官方 App 手动恢复，再在 Helper 核对并清除提醒。未完成的项目不会启用。

<p align="center"><img src="images/helper-zh.png" width="450" alt="模拟耳机已通过关闭和深度降噪验证，通透仍可继续添加"></p>

上图使用模拟耳机。打勾的「关闭」和「降噪」已保存，通透还可以继续添加。

## 只能看到部分功能时

普通音频连接无法提供厂商控制指令。需要设备提供[可识别的服务](COMPATIBILITY.md#本机适配)和对应状态。若手机 App 占用连接，可先关闭它，再重新测试。BLE 适配需要系统已连接且可以唯一识别的外设。每副耳机保留一套控制协议，切换查看其他服务时会保留原配置，只有确认替换才会覆盖。固件或身份信息变化后可能需要重新验证。

**系统电量**　如果首页提供「系统电量」，可单独核对 macOS 提供的电量。先对照首次读数，在蓝牙设置里断开这台设备并保留配对，等提示后再连接。核对重连读数，确认启用后，主面板只显示两次都读到的电量项。

**反馈**　可填写公开型号，预览并复制检测结果，或选「在 GitHub 打开」。后者会将草稿传给 GitHub，确认创建 Issue 后才会公开。请勿填写昵称、设备地址或序列号。

## 贡献者电量脚本

如需向公共型号库贡献电量配置，可用下列脚本生成文件和反馈草稿。日常适配使用上面的 HeyBuds Helper 即可。

1. 在「系统设置 → 蓝牙」连接耳机或音箱。使用产品出厂蓝牙名，同名设备一次只连接一台。
2. 打开[适配助手](../scripts/heybuds-adapt.rb)，点击右上角的下载按钮，将 `heybuds-adapt.rb` 保存到「下载」。
3. 打开「终端」，粘贴以下命令并按回车。

```sh
ruby ~/Downloads/heybuds-adapt.rb
```

按提示选择设备，输入公开的出厂型号，核对屏幕上的电量。手动断开再重连，确认两次读数都与 macOS 显示的一致后，输入 `y` 保存。找不到设备时，检查终端的蓝牙权限，按回车重新查找。输入 `q` 可退出。想先试用可在命令末尾加 `--demo`，演示不访问蓝牙，也不写文件。

## 提交 PR

助手会在「下载」中新建一个 `HeyBuds-…` 文件夹。打开文件核对公开型号，移除个人信息。

1. [Fork HeyBuds](https://github.com/abaichuan1017/HeyBuds/fork)。在自己的仓库打开 `Sources/HeyBudsProtocol/Resources/`，选择 **Add file → Upload files**，只上传生成的 `SystemBattery-….json` 并提交。
2. 在自己的仓库选择 **Contribute → Open pull request**。将 `PR.md` 的内容粘贴到描述里，补充固件版本和实际测试结果，然后提交。无需上传这个 Markdown 文件。

配置只包含公开型号和两次均读到的电量项。内置配置只匹配同名系统音频设备，不会覆盖品牌协议。开发者可先把 JSON 放入上述资源目录，按[构建指南](../CONTRIBUTING.md)测试。

**只生成了 Issue.md？** 系统没有提供可重复读取的耳机电量。检查草稿后可以[提交设备反馈](https://github.com/abaichuan1017/HeyBuds/issues/new/choose)。降噪、EQ 等品牌功能需要单独的协议支持，欢迎带着公开资料和测试结果提交 PR。

## English

**[Download HeyBuds Helper](https://github.com/abaichuan1017/HeyBuds/releases/download/v1.4.2/HeyBudsHelper-arm64.dmg)** · [Download HeyBuds 1.4.2](https://github.com/abaichuan1017/HeyBuds/releases/download/v1.4.2/HeyBuds-arm64.dmg)

Use an Apple Silicon Mac running macOS 26 or later. Only HeyBuds is needed for everyday use. For an unlisted device, choose **Set up my device…** in HeyBuds settings to download the optional Helper. Drag each app into Applications. Update older versions of HeyBuds to 1.4 or later so the app can load your saved controls.

### Test the connection

1. Connect your headphones in Bluetooth Settings. Open HeyBuds Helper and grant Bluetooth access. Disconnect other devices with the same name.
2. Select the headphones at the top left and click **Test connection**. The first check reads status without changing listening modes. HeyBuds pauses its controls while Helper is testing. Audio stays connected.
3. Expand **Bluetooth status** to inspect battery, firmware and reported settings or select **Check other Bluetooth services**. For supported models, testing preserves built-in controls.

### Add controls

- **Noise control**. Choose Off on the headphones or in the manufacturer’s app. Select Off in Helper and record it. Switch to ANC, select ANC and record again. If your headphones lack Off, use Transparency. You need two distinct readings.
- **Test and restore**. Follow the prompt to test the first mode, listen for the change, then restore the second. Both actions change the headphones. Helper saves the pair after verifying both changes. Choose **Add transparency** to test a third mode.
- **Dual connection**. If available, choose **Read switch**, test it and restore it, or click **Skip**. Turning it off may disconnect your other device. You may need to reconnect it manually.
- **Other settings**. Some headphones report EQ, spatial audio or gaming controls. Pause playback before testing mute.

**Stop setup** at any time. Verified features are saved individually on this Mac. Select the same headphones in HeyBuds to use them. Return to Helper to add or remove controls. If you stop after a change but before restoration, restore the original setting on your headphones or in the manufacturer’s app, then confirm in Helper to clear the reminder. Unfinished controls stay disabled.

<p align="center"><img src="images/helper-en.png" width="450" alt="Off and High ANC verified on a simulated headset. Transparency is still available to test."></p>

The example uses simulated headphones. Off and High ANC are saved. Transparency can still be added.

### If only some features appear

Controls require a [recognized service](COMPATIBILITY.md#本机适配) with readable state. Close the phone app if it holds the connection. BLE setup requires a unique peripheral already connected to macOS. One control protocol is saved per device. Checking another service keeps your existing profile until you confirm replacement. Changes to device identity or firmware may require verification again.

**System battery**. When available, check the first readings against macOS. Disconnect in Bluetooth Settings, keep the device paired, then reconnect when prompted. Confirm both readings to enable fields reported twice.

**Feedback**. Enter the public model name and review the draft. Copy it or choose **Open in GitHub** to send it to GitHub. It becomes public when you create the issue. Omit nicknames, addresses and serial numbers.

### Battery script for contributors

Use this optional script to contribute a battery profile or a feedback draft to the public catalog.

1. Connect one pair of headphones or a speaker under its factory Bluetooth name. Disconnect other devices with the same name.
2. Open the [assistant](../scripts/heybuds-adapt.rb) and use **Download raw file** to save it to Downloads. Run this in Terminal.

```sh
ruby ~/Downloads/heybuds-adapt.rb --en
```

3. Choose the device, enter its public factory name and check the readings. Disconnect and reconnect, then compare the readings with macOS again. Confirm with `y` to save. Check Terminal’s Bluetooth permissions if needed. Enter rescans the list and `q` exits. Append `--demo` to try it without reading Bluetooth data or saving files.

### Share your profile

Review the new `HeyBuds-…` folder in Downloads for personal information. [Fork HeyBuds](https://github.com/abaichuan1017/HeyBuds/fork) and use **Add file → Upload files** in your fork’s `Sources/HeyBudsProtocol/Resources/` directory. Commit only `SystemBattery-….json`. Choose **Contribute → Open pull request**, paste the text from `PR.md` into the description and add your firmware version and actual test results.

The profile contains the public model and battery fields observed twice. Builds from `main` use it only for an exact name match in system audio mode. It cannot override a brand protocol. To test locally, put the JSON in the resource directory and [build from source](../CONTRIBUTING.md).

If only `Issue.md` appears, macOS did not provide repeatable headphone battery readings. Review the draft and [open an issue](https://github.com/abaichuan1017/HeyBuds/issues/new/choose). Contributions for ANC, EQ or other controls need protocol documentation and separate tests.
