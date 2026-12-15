# 为自己的设备适配

[English](#english) · [完整型号清单](SUPPORTED_DEVICES.md) · [返回首页](../README.md)

**1.4 开发版**在设备菜单中提供「设备适配」。未适配设备也可以点击音量下方的「为此设备适配」。已安装的 1.3 可使用下方的独立电量助手。

## 检查降噪开关

1. 保持耳机与 Mac 连接，打开「设备适配」→「降噪开关」。先用耳机按键或官方 App 切到「关闭」，不要选「通透」。看一下 HeyBuds 的读数，再点「已切到关闭」。
2. 用同一种方式开启降噪，等读数更新后点「已切到降噪」。有「刷新状态」按钮时可手动刷新。
3. 两次读数都匹配、型号和控制协议均支持时，按顺序点击「测试关闭」「测试开启」。每次点击都会实际切换模式，必须收到耳机对应的状态回报才会通过。

**没有测试按钮？** 如果耳机只有系统音频连接、缺少模式回读或没有可用的控制协议，可点「反馈」。没有关闭档的耳机也可以直接反馈。手动切换只用于比对，不会为未知型号生成控制指令。

## 在本机启用电量

1. 连接未适配的蓝牙耳机或音箱，选择「设备适配」→「电量」。
2. 对照 macOS 核对电量。在「蓝牙设置」断开这台设备，等窗口提示后重新连接。保留配对即可。
3. 检查两次读数，点击「确认并在本机使用」。打开菜单栏面板即可查看电量。在「电量」页可移除本机配置或再次反馈。

只有两次都能读取的电量项才会启用。配置仅用于这台 Mac 上的对应设备，无需登录。

## 反馈结果

成功和失败都可反馈。手动填写公开型号，核对预览后可复制，或选择「在 GitHub 打开」。打开时会把预览中的型号、版本和检测结果传给 GitHub，登录并确认创建 Issue 后才会公开。降噪反馈会区分手动切换、识别到的服务类别、模式读数和开关测试结果。请勿填写昵称、地址或序列号。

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

In **1.4 development builds**, open **Device support** from the device menu or **Add support for this device** below the volume slider. For 1.3, see the standalone battery assistant below.

### Check the ANC switch

1. Keep the headset connected to your Mac. Open **Device support → ANC switch**. Use the headset or companion app to choose Off, not Transparency. Check the reading and click **Off selected**.
2. Turn ANC on the same way. Wait for the reading to change, then click **ANC selected**. Use **Refresh** if available.
3. If both readings match and the model supports verified control, choose **Test off**, then **Test on**. Each click changes the actual mode. Both changes require confirmation from the headset.

If there is no Off mode, no readback or no known control protocol, choose **Feedback**. Manual observations alone cannot establish the control commands for an unknown model.

### Enable battery levels locally

1. Connect an unsupported headset or speaker and choose **Device support → Battery**.
2. Compare the levels with macOS. Disconnect in Bluetooth Settings, keep the device paired, then reconnect when prompted.
3. Check both readings and select **Confirm and enable**. Reopen the menu bar panel. Return to **Battery** to remove the profile or share feedback later.

Only fields seen twice are enabled, for this device on this Mac. No account is required.

### Share feedback

Even if the check fails, you can enter the public model name and review the draft. Copy it locally or select **Open in GitHub** to send the model, versions and results to GitHub. ANC feedback distinguishes manual actions, recognized service families, mode readings and control checks. Sign in and create the issue to publish it. Omit nicknames, addresses and serial numbers.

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
