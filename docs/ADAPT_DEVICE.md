# 为我的设备适配

[English](#english) · [型号清单](SUPPORTED_DEVICES.md) · [返回首页](../README.md)

## HeySound Helper 1.0

在 Apple Silicon Mac 上使用 macOS 26 或更高版本。日常控制耳机只需 HeyBuds，控制音箱可安装 HeySpeaker。打开 [下载区](../README.md#下载) 或在 HeyBuds 设置中点「为我的设备适配…」获取独立助手。已保存的耳机配置可以继续使用。

先选「蓝牙耳机」或「蓝牙音箱」。助手会分别在 [HeyBuds](https://github.com/HeySound/HeyBuds/releases) 或 [HeySpeaker](https://github.com/HeySound/HeySpeaker/releases) 核对最新正式版和内置适配配置。版本检查不会上传设备信息。离线、只有测试版或配置不匹配时，请按界面提示重试或更新助手。

## 测试连接

1. 在 macOS 蓝牙设置中连接耳机，在 HeySound Helper 选择「蓝牙耳机」，允许蓝牙访问。若附近有同名设备，先断开其他同名设备。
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

## 音箱适配

先退出 HeySpeaker 及手机控制应用，暂停播放。进入「蓝牙音箱」，等待扫描结束。若附近有同名设备，请先断开其他同名设备，再重新扫描并测试连接。

- 将蓝牙音箱设为 Mac 的默认输出，可检查音量调节。助手会短暂降低音量再恢复。音量低于 10% 时跳过。
- EDIFIER M60 可检查背光计时与输入源，M90 可检查输入源。Klipsch ProMedia Lumina 2.1 仅在识别到对应硬件和固件 1.0.1 时检查灯光与输入源。切换输入可能中断播放或播放其他来源。
- 可逐项跳过或停止。测试中停止时，助手会先尝试恢复。恢复未确认时请在音箱或 Mac 上核对。重新打开 HeySpeaker 0.3，在「适配与反馈」中查看本机记录、预览报告并选择私下发送或导出。HeySpeaker 不自动发送。控制音箱时仍需重新核对设备。

## 结果与隐私

完成或停止后，先在本机保存结果。可点「在访达中查看」或导出 JSON。预览只显示产品与助手版本、公开型号、可确认的耳机数字固件版本和功能验证结果。未识别的设备只显示类别，不附固件。设备地址、蓝牙昵称、序列号、日志和健康数据不会进入报告。

「私下反馈」无需登录，报告通过 Cloudflare 交给维护者的 GitHub 私有仓库。默认不自动发送。主动勾选记住并成功提交后，后续报告发送前仍可取消，在助手首页可关闭自动发送。失败时报告保留在本机。另可选择邮件草稿并填写收件人，或确认打开预填的公开 GitHub Issue。后者会将预览内容交给 GitHub，提交 Issue 后所有人可见。

## 贡献者电量脚本

如需向公共型号库贡献电量配置，可用下列脚本生成文件和反馈草稿。日常适配使用上面的 HeySound Helper 即可。

1. 在「系统设置 → 蓝牙」连接耳机或音箱。使用产品出厂蓝牙名，同名设备一次只连接一台。
2. 打开[适配助手](../scripts/heybuds-adapt.rb)，点击右上角的下载按钮，将 `heybuds-adapt.rb` 保存到「下载」。
3. 打开「终端」，粘贴以下命令并按回车。

```sh
ruby ~/Downloads/heybuds-adapt.rb
```

按提示选择设备，输入公开的出厂型号，核对屏幕上的电量。手动断开再重连，确认两次读数都与 macOS 显示的一致后，输入 `y` 保存。找不到设备时，检查终端的蓝牙权限，按回车重新查找。输入 `q` 可退出。想先试用可在命令末尾加 `--demo`，演示不访问蓝牙，也不写文件。

## 提交 PR

助手会在「下载」中新建一个 `HeyBuds-…` 文件夹。打开文件核对公开型号，移除个人信息。

1. [Fork HeyBuds](https://github.com/HeySound/HeyBuds/fork)。在自己的仓库打开 `Sources/HeyBudsProtocol/Resources/`，选择 **Add file → Upload files**，只上传生成的 `SystemBattery-….json` 并提交。
2. 在自己的仓库选择 **Contribute → Open pull request**。将 `PR.md` 的内容粘贴到描述里，补充固件版本和实际测试结果，然后提交。无需上传这个 Markdown 文件。

配置只包含公开型号和两次均读到的电量项。内置配置只匹配同名系统音频设备，不会覆盖品牌协议。开发者可先把 JSON 放入上述资源目录，按[构建指南](../CONTRIBUTING.md)测试。

**只生成了 Issue.md？** 系统没有提供可重复读取的耳机电量。检查草稿后可以[提交设备反馈](https://github.com/HeySound/HeyBuds/issues/new/choose)。降噪、EQ 等品牌功能需要单独的协议支持，欢迎带着公开资料和测试结果提交 PR。

## English

### HeySound Helper 1.0

Use an Apple silicon Mac running macOS 26 or later. Get the optional Helper from the [downloads section](../README_EN.md#download) or choose **Set up my device…** in HeyBuds settings. Existing headphone profiles remain available.

Choose **Bluetooth headphones** or **Bluetooth speakers**. Helper checks the latest stable release from [HeyBuds](https://github.com/HeySound/HeyBuds/releases) or [HeySpeaker](https://github.com/HeySound/HeySpeaker/releases) against its bundled setup profile. This check sends no device information. If offline, if only a prerelease exists or if the profile does not match, retry later or update Helper.

### Test the connection

1. Connect your headphones in Bluetooth Settings. Choose **Bluetooth headphones** in HeySound Helper and grant Bluetooth access. Disconnect other devices with the same name.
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

### Speaker setup

Quit HeySpeaker and phone controllers, pause playback and choose **Bluetooth speakers**. Wait for scanning to finish. If several devices share a name, disconnect the other devices and scan again.

- Choose the default Bluetooth output to check system volume. The test lowers the volume briefly and restores it. It skips levels below 10%.
- Check input selection on EDIFIER M60 and M90, and backlight timing on M60. Klipsch ProMedia Lumina 2.1 requires a matching hardware identity and firmware 1.0.1 to check lighting and input. Changing inputs may interrupt playback or play another source.
- Skip a step or stop at any time. If a change is in progress, Helper attempts to restore the setting first. Check your speaker or Mac if restoration cannot be confirmed. Reopen HeySpeaker 0.3 and choose **Setup & feedback** to review, send privately or export saved results. HeySpeaker never submits automatically. It checks the speaker again before enabling controls.

### Results and privacy

Finishing or stopping saves a local report. Reveal it in Finder or export JSON. The preview includes product and Helper versions, a public model, optional numeric headphone firmware and test outcomes. Unknown devices use a generic category without firmware. Reports exclude Bluetooth addresses, nicknames, serial numbers, logs and health data.

Private feedback goes through Cloudflare to the maintainer’s private GitHub repository. No account is required. Automatic sending is off by default. After you opt in and confirm a successful submission, you can still cancel individual reports or turn off automatic sending on the home screen. A failed submission stays local. You can also draft an email and add a recipient, or open a prefilled public GitHub issue. Opening that draft sends the preview to GitHub. Submitting the issue makes it public.

### Battery script for contributors

Use this optional script to contribute a battery profile or a feedback draft to the public catalog.

1. Connect one pair of headphones or a speaker under its factory Bluetooth name. Disconnect other devices with the same name.
2. Open the [assistant](../scripts/heybuds-adapt.rb) and use **Download raw file** to save it to Downloads. Run this in Terminal.

```sh
ruby ~/Downloads/heybuds-adapt.rb --en
```

3. Choose the device, enter its public factory name and check the readings. Disconnect and reconnect, then compare the readings with macOS again. Confirm with `y` to save. Check Terminal’s Bluetooth permissions if needed. Enter rescans the list and `q` exits. Append `--demo` to try it without reading Bluetooth data or saving files.

### Share your profile

Review the new `HeyBuds-…` folder in Downloads for personal information. [Fork HeyBuds](https://github.com/HeySound/HeyBuds/fork) and use **Add file → Upload files** in your fork’s `Sources/HeyBudsProtocol/Resources/` directory. Commit only `SystemBattery-….json`. Choose **Contribute → Open pull request**, paste the text from `PR.md` into the description and add your firmware version and actual test results.

The profile contains the public model and battery fields observed twice. Builds from `main` use it only for an exact name match in system audio mode. It cannot override a brand protocol. To test locally, put the JSON in the resource directory and [build from source](../CONTRIBUTING.md).

If only `Issue.md` appears, macOS did not provide repeatable headphone battery readings. Review the draft and [open an issue](https://github.com/HeySound/HeyBuds/issues/new/choose). Contributions for ANC, EQ or other controls need protocol documentation and separate tests.
