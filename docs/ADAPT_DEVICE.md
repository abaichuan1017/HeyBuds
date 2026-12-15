# 为自己的设备适配

[English](#english) · [完整型号清单](SUPPORTED_DEVICES.md) · [返回首页](../README.md)

如果 HeyBuds 只显示连接状态和音量，而 macOS 能显示耳机电量，你可以用这个助手为主面板补充电量显示。**不需要写代码。** 助手只读取本机的系统蓝牙信息，不向设备发送控制指令，也不会自动上传文件。

## 在 Mac 上运行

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

配置只包含公开型号和两次均读到的电量项。当前 `main` 构建只为名称完全匹配的系统音频设备读取这些电量，不会覆盖品牌协议。已安装的 1.3 不会自动载入新配置。开发者可先把 JSON 放入上述资源目录，按[构建指南](../CONTRIBUTING.md)测试。

**只生成了 Issue.md？** 系统没有提供可重复读取的耳机电量。检查草稿后可以[提交设备反馈](https://github.com/abaichuan1017/HeyBuds/issues/new/choose)。降噪、EQ 等品牌功能需要单独的协议支持，欢迎带着公开资料和测试结果提交 PR。

## English

If HeyBuds shows only connection status and volume but macOS reports your battery level, you can add battery readings to the main panel. The assistant reads local Bluetooth information without sending device commands or uploading data.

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
