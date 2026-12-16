# 为自己的设备适配

[English](#english) · [完整型号清单](SUPPORTED_DEVICES.md) · [返回首页](../README.md)

**1.4 开发版**可以为未收录的耳机在本机添加控制。配置只对这副耳机生效，无需账号或 PR。1.3 用户可以使用下方的独立电量助手。

## 为未收录的耳机添加控制

1. 在 Mac 的蓝牙设置里连接耳机。在 HeyBuds 选中它，点音量下方的「为此设备适配」→「蓝牙状态与功能」→「开始适配」。首次检测只读取状态。点开「蓝牙状态」可查看耳机提供的电量、佩戴、固件、编解码器和各项设置。
2. 在「适配功能」选「降噪与通透」。用耳机按键或官方 App 选「关闭」，点「记录当前模式」。切换到「降噪」，点「记录第二个模式」。没有关闭档可以改选通透。记录时 HeyBuds 会重新读取耳机，读数相同就不会继续。
3. 点「测试切到关闭」，听一下实际效果，再按提示恢复到第二个模式。两次操作都会改变耳机设置，HeyBuds 需要读回两次对应状态。若中途断开，请手动恢复。
4. 选「继续适配」可以加上通透或另一档降噪，也可以选择 EQ、空间音频等其他项目。佩戴检测、游戏模式等开关只需「读取开关」，再测试切换与恢复。测试输出静音前请暂停播放。
5. 点「保存到本机」。降噪按钮会出现在主面板，其他已验证开关在主面板、「高级功能」或「多设备连接」。从「管理本机适配」可以继续添加或移除。重连时重新核对设备与可用功能，设备信息变化后需再次验证。

**只看到部分状态？** 可以先保存可读取的状态。若有多种服务，在「蓝牙状态」右侧切换。每副耳机保留一套控制协议，切换查看不会覆盖原配置。低功耗蓝牙需要 Mac 已连接到对应服务，且能唯一匹配设备。若手机 App 占用连接，可先关闭它，再重新检测。

**没有降噪选项？** 普通音频连接无法提供厂商的控制指令。未识别的协议、需要额外认证或缺少状态回读时，不会生成开关。可以先核对系统电量，或反馈型号和检测结果。[协议及功能范围](COMPATIBILITY.md#本机适配)

已收录的型号仍可从「设备菜单 → 设备适配」检查已有降噪开关。

## 在本机启用电量

1. 连接未适配的蓝牙耳机或音箱，选择「设备适配」→「系统电量」。
2. 对照 macOS 核对电量。在「蓝牙设置」断开这台设备，等窗口提示后重新连接。保留配对即可。
3. 检查两次读数，点击「确认并在本机使用」。打开菜单栏面板即可查看电量。在「系统电量」页可移除本机配置或再次反馈。

只有两次都能读取的电量项才会启用。配置仅用于这台 Mac 上的对应设备，无需登录。

## 反馈结果

成功和失败都可反馈。手动填写公开型号，核对预览后可复制，或选择「在 GitHub 打开」。打开时会把预览中的型号、版本和检测结果传给 GitHub，登录并确认创建 Issue 后才会公开。本机适配反馈列出识别的服务、可读取的状态类别和双向验证通过的功能。请勿填写昵称、地址或序列号。

## 独立助手（1.3 用户和贡献者）

独立脚本可检查电量、生成配置和反馈草稿。已安装的 1.3 无法载入这些配置。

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

**1.4 development builds** can enable controls for an unlisted headset on this Mac. No account or pull request is required. For 1.3, see the standalone battery assistant below.

### Set up unlisted headphones

1. Connect your headset in Bluetooth Settings. Select it in HeyBuds and choose **Add support for this device → Status & controls → Start setup**. Setup starts with a read-only check. Expand **Bluetooth status** for available battery, wear, firmware, codec and settings data.
2. Choose **Noise control**. Select Off on your headset or in its app and click **Record current mode**. Switch to ANC and click **Record second mode**. If Off is unavailable, use Transparency instead. HeyBuds needs two distinct readings.
3. Click **Test Off**, listen for the change, then restore the second mode when prompted. Both actions change the headset and require matching readbacks. If interrupted, restore the setting manually.
4. Choose **Set up another option** to add another mode, EQ preset or spatial audio option. For switches such as in-ear detection or gaming mode, choose **Read switch**, then test and restore. Pause playback before testing output mute.
5. Choose **Save locally**. Use ANC in the main panel and other verified controls in the panel, **Advanced features** or **Connected devices**. Choose **Manage local controls** to add or remove settings. HeyBuds rechecks the device and available features on reconnect. Changed device information requires verification again.

You can save read-only status. If several services are available, use the Bluetooth status menu to switch. One control protocol is saved per device. BLE setup needs a unique matching peripheral already connected to macOS. Close the companion app and retry if it holds the connection.

Audio playback alone cannot reveal ANC commands. Unknown protocols, additional authentication or missing readbacks can prevent control. You can still check system battery levels or share your results. Listed models retain the existing ANC check.

### Enable battery levels locally

1. Connect an unsupported headset or speaker and choose **Device support → System battery**.
2. Compare the levels with macOS. Disconnect in Bluetooth Settings, keep the device paired, then reconnect when prompted.
3. Check both readings and select **Confirm and enable**. Reopen the menu bar panel. Return to **System battery** to remove the profile or share feedback later.

Only fields seen twice are enabled, for this device on this Mac. No account is required.

### Share feedback

Even if the check fails, you can enter the public model name and review the draft. Copy it locally or select **Open in GitHub** to send the model, versions and results to GitHub. Local setup feedback lists recognized services, readable fields and controls verified in both directions. Sign in and create the issue to publish it. Omit nicknames, addresses and serial numbers.

### Standalone assistant for 1.3 users and contributors

This script prepares a profile or feedback draft. Installed copies of 1.3 cannot load new profiles.

1. Connect one pair of headphones or a speaker under its factory Bluetooth name. Disconnect other devices with the same name.
2. Open the [assistant](../scripts/heybuds-adapt.rb) and use **Download raw file** to save it to Downloads. Run this in Terminal.

```sh
ruby ~/Downloads/heybuds-adapt.rb --en
```

3. Choose the device, enter its public factory name and check the readings. Disconnect and reconnect, then compare the readings with macOS again. Confirm with `y` to save. Check Terminal’s Bluetooth permissions if needed. Enter rescans the list and `q` exits. Append `--demo` to try it without reading Bluetooth data or saving files.

### Share your profile

Review the new `HeyBuds-…` folder in Downloads for personal information. [Fork HeyBuds](https://github.com/abaichuan1017/HeyBuds/fork) and use **Add file → Upload files** in your fork’s `Sources/HeyBudsProtocol/Resources/` directory. Commit only `SystemBattery-….json`. Choose **Contribute → Open pull request**, paste the text from `PR.md` into the description and add your firmware version and actual test results.

The profile contains the public model and battery fields observed twice. Builds from `main` use it only for an exact name match in system audio mode. It cannot override a brand protocol or change an installed copy of 1.3. To test locally, put the JSON in the resource directory and [build from source](../CONTRIBUTING.md).

If only `Issue.md` appears, macOS did not provide repeatable headphone battery readings. Review the draft and [open an issue](https://github.com/abaichuan1017/HeyBuds/issues/new/choose). Contributions for ANC, EQ or other controls need protocol documentation and separate tests.
