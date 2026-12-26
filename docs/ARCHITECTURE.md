# 实现说明

## 数据流

`IOBluetooth / CoreBluetooth → EarbudTransport → DeviceSession 品牌路由 → 各品牌编解码与状态归一化 → AppModel → SwiftUI`

OPPO 同时保留 RFCOMM 与 BLE GATT；vivo/华为/小米旧系列/漫步者由 `BrandSession` 处理自己的线制，明确列出的小米型号使用独立 `XiaomiSession` 或只读 `XiaomiBatterySession`，均不调用 OPO 握手或封包。RFCOMM 按各品牌服务 UUID 的 SDP 记录获取通道；Tune 770NC 单独使用该型号上游明确给出的通道 21，不扫描候选通道。标准 SPP 只用于已识别的指定型号，不凭通用串口服务判定品牌。OPPO BLE 只发现已知控制服务和写入／通知特征，先检索系统已连接外设，再定向扫描。传输间按序切换，同一会话不会同时打开两条链路。

## 未收录设备的本机控制

主程序与独立的 HeySound Helper 共用 `HeyBudsKit` 的设备状态、控件、配置和连接规则。主程序始终负责菜单栏、设置和应用内更新。Helper 只在用户选择设备、测试连接后接管控制通道。应用存活与控制权使用分开的文件锁。停止、退出或中断后由主程序重新核对设备与已保存的配置，无需切断音频。

显式选择绑定原蓝牙设备。身份缺失、同名冲突或控制权不明时停止适配。连接和状态首次验证成功后可以单独保存。开始切换前写下设备摘要与待恢复的项目，正常恢复后清除。意外退出时保留提醒，下次只提示用户核对，应用不会凭提醒发送指令。

`LocalSession` 复用主面板的 `DeviceSession` 生命周期。首次由用户启动，先核对当前配对记录和音频连接。经典蓝牙只匹配专用 SDP 服务。BLE 从[系统已连接的外设](https://developer.apple.com/documentation/corebluetooth/cbcentralmanager/retrieveconnectedperipherals%28withservices%3A%29)中按服务筛选，需要名称唯一、外设标识摘要匹配，再检查服务与特征。出现身份冲突时停止，不扫描附近的同名设备。

- 各协议独立解码。OPOv1 需要产品 ID 和能力位图，写入前同时检查读写能力。GAIA 限定版本 4。JBL 只使用 Protocol 3 的听音模式帧。Maestro 需要正常的设备握手。
- 标准 GATT 依据 [Bluetooth SIG 分配表](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/Assigned_Numbers/out/en/index-en.html)识别电量与音量服务。输出静音遵循 [Volume Control Service](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/77401-VCS-html5/out/en/index-en.html)，要求回读目标状态且变更计数器正好加一。电量特征只读，多个未标明部位的电量服务不会被当作左右耳。
- [Fast Pair 消息流](https://developers.google.com/nearby/fast-pair/specifications/extensions/messagestream)只解析[设备信息](https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceinformation)和[听音模式](https://developers.google.com/nearby/fast-pair/specifications/extensions/hearablecontrols)。模式写入需要[消息认证](https://developers.google.com/nearby/fast-pair/specifications/extensions/mac)，应用不收集密钥，也不发送该写入。
- 单次测试按顺序读取当前值、写入用户确认的目标、重新读取。切换与恢复都通过后，才逐项原子保存这一对取值。主面板只显示实际可用且通过验证的选项。本机配置保留设备和协议身份摘要、服务类型及验证过的取值，不保存报文、昵称或实时读数，不修改公共型号库。

## 适配版本与反馈

助手每次选择产品时，分别从 `HeySound/HeyBuds` 或 `HeySound/HeySpeaker` 分页核对最新正式发行记录、附件和唯一的兼容标记。标记只能选择编译进助手的配置，不能提供指令或请求地址。耳机与音箱使用独立连接流程和互斥锁。音箱测试回读原值、目标和恢复值。HeySpeaker 与助手共用本机音箱记录和同一把控制锁，历史记录可供查看与反馈。每次连接仍需核对身份与能力。无法完整读取的历史文件不会被新结果覆盖。

适配结果与设备配置分开保存。报告只使用公开型号白名单、版本和枚举化的测试结果，未知设备用通用类别。用户选择私下反馈时，固定 HTTPS 端点将经过校验的报告写入私有 Issue。自动发送默认关闭。网络失败不会改投公开渠道。公开 Issue 和邮件由用户选择并确认。详见[适配指南](ADAPT_DEVICE.md#结果与隐私)。

## 生命周期与写入

- 设备会话将所有请求放入异步串行队列，发送完成和响应到达后才释放队列。响应按命令和序列匹配，避免超时旧响应确认新请求。写完成回调有独立超时与取消处理；未结束的写入会关闭通道后交还控制权。
- RFCOMM 的 NSData 由传输持有直到异步写完成回调；按 MTU 分块。BLE 遵循特征写属性、最大长度及无响应写背压。
- 重连创建新会话，旧会话回调失效。断连清空实时状态，待处理请求收到取消结果。
- 配对设备列表依赖启动、打开界面、唤醒、蓝牙及音频事件更新。对已连接的设备，界面展开时加快状态复查，关闭时降低频率。OPO 和 Sony 会话睡到下次读数或电量到期，收到相关事件时提前唤醒。已收到的通知延后相应轮询；缺失超过两分钟的电量不再显示为当前值。
- 用户主动断开后不自动连接；睡眠停止控制会话，唤醒保留用户之前的断开意图。
- 模式和开关的界面值来自设备。可读设置写后再读，只用本次响应中实际解析到的字段确认；缺失或损坏的字段不能用缓存补齐。T500 使用写入后收到的新通知确认；查找耳机这类无读接口只返回“请求已发送”。
- 应用操作、刷新、重连和 EQ 编辑绑定会话身份；旧会话任务不能更新新会话的界面状态。低电量提醒按设备和电池位置分别去重，充电或恢复电量后重新允许提醒。

## 可选健康功能

- 主应用的健康开关默认关闭。启用后，只观察当前选中耳机的音频输出活动。输出停止时结算区间。切换耳机、睡眠、让出控制或退出时还会移除对应监听。只有双耳状态都明确为摘下或入盒时才排除这段输出时间。保持打开的静音流可能计入时长。
- 本机按设备标识摘要保存近七天的每日总时长和音量加权统计。音量为系统百分比，不换算入耳声压。关闭功能保留汇总，用户可在健康页清除。提醒默认关闭，用户主动打开后才申请通知权限。
- OPPO、一加按产品 ID、型号配置与固件能力位 40 同时检查。颈椎健康单独开启，仅在查看健康页时读取校准状态、支持的开关和最多七天的分时统计。姿态数据仅驻留内存，离开页面即释放。未分类时段不计入有效佩戴或低头占比。
- 监测、疲劳、活动及提示音的修改需单独操作并回读。手动校准额外检查能力位 19 和双耳佩戴，收到传感器成功事件后再次确认校准状态。关闭本机同步保留耳机内置设置。协议依据见[上游说明](../THIRD_PARTY_NOTICES.md#encodeck)。

## 界面与资源

使用 `NSStatusItem` 和 `NSPopover` 的系统开合行为，SwiftUI 管理可滚动的 360pt 面板。SDK 27 同名 State 宏在 CLT 中没有插件，代码用指向原生 `SwiftUI.State` 的类型别名选择标准属性包装器；没有改动 SDK。

主分支的 2.0 最低支持 macOS 26，使用原生 Liquid Glass 控件。macOS 13 至 15 使用独立维护的 HeyBuds Classic 1.0。减少透明度时，面板、连接弹窗和降噪按钮使用实色背景。

`PanelNavigation` 记录进入设置前的页面。切页只对新内容做短距离位移，避免系统开关在淡入期间闪烁。降噪按钮分别表示等待回读的目标和设备已报告的模式。刷新、写入和降噪共用操作取消及会话校验。连接弹窗在原窗口完成淡出后才处理队列中的下一项，立即关闭或替换会使旧回调失效。减少动态效果时跳过位移、数值过渡和自定义提示动画。

`BatteryDisplay` 为菜单栏、面板、连接提示和低电量提醒统一电池顺序与有效期。按最早到期的读数安排一次复查，不唤起设备扫描。单电池和仅有编号的耳机不推断左右位置。相同读数可以延长有效期，无须重绘菜单栏。

型号资源包含保留原始结构的上游 JSON 和独立型号补充表，保留完整未知字段及固件约束。支持的功能由型号、运行时能力位与已成功解析的响应共同约束。设备控制不依赖网络。用户主动检查更新时使用 Sparkle 的原生窗口与安装辅助服务，通过签名 feed 下载并验证发行包。

## 多品牌

- [1.4 新增配置](DEVICES_1_4.md)分开处理品牌标识与服务。ROSE 的服务也匹配部分 Soundcore 规则，只有服务不能区分品牌。同一型号使用不同经典蓝牙与 BLE 名称时，按厂商规则合并候选并检查唯一性。匹配不明确时不发送控制。
- 带流控的通道在写入前复核外设身份，只从请求的最后一个分片提交时开始匹配回复。早于系统写完成回调的有效回复会保留。在发送前到达的旧回复无法确认当前请求。

- `BrandCatalog` 将原始配置转换为统一型号、降噪、EQ 和开关能力。最长型号名优先，避免 FreeBuds Pro 吞掉 Pro 2–5；vivo 项目代号只接受完整令牌。
- `BrandFrameCodec` 增量处理 GAIA、华为 Legacy/MBB、RCSP 和漫步者流；长度、CRC/校验和、完整 TLV 均检查。MBB 未解释的分片不解读为设置状态，且原表所有华为型号仍走 Legacy。
- `Command.*` 在新后端只作为已有 UI 的能力键。线上的命令由品牌模块产生；OPPO 原始 query 接口拒绝其他品牌。
- 协议家族依据独立的服务／名称识别；手动型号仅在同家族内选择，不能改变服务或线协议。未知协议不试探连接，跨家族的旧型号覆盖被忽略并在设置中提示。
- 配对设备按蓝牙主类别筛选。音频设备默认显示，电脑、手机和外设等默认隐藏。类别未知时检查 A2DP Sink、Headset、Hands-Free 或实际系统音频输出。用户可在「管理设备」中覆盖自动结果或恢复自动筛选。隐藏设备不关闭系统音频，手动调整列表不触发连接提醒。
- 对已配对设备读取 macOS 缓存的主 Device ID 记录，按厂商编号来源、厂商 ID、产品 ID 三者匹配已知 Sony 和 Bose 型号。Sony 连接后还会核对 MDR 返回的型号。经典蓝牙通过设备地址选择耳机，界面显示系统昵称。[Bluetooth Device ID Profile](https://www.bluetooth.com/specifications/specs/device-id-profile-1-3/)
- 森海塞尔的专用服务提供只读型号查询。Nothing／CMF 同时公布控制服务和 Fast Pair 服务时，先通过 Fast Pair 读取型号再选择解码器。支持原生身份查询的四款还会通过品牌协议核对型号。通用串口、音频服务或 Fast Pair 服务本身都无法区分具体型号。[Fast Pair 型号事件](https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceinformation)
- 华为多设备列表收集完整计数后再发布；超时保留原列表，不把半张列表当完整列表。只有能识别本机地址时才开放连接操作，并保护当前 Mac。
- 公开写操作必须通过型号和有效回读门控。无法回读的查找命令及 FreeBuds 3 旧开关仅返回“已发送”，不乐观勾选。vivo 双连开启状态没有确认的读接口，保留未知；列表管理在有真实响应时开放。
- 无盒的头戴式/颈挂/眼镜沿用同一电量区域，按原型号表显示单电池；三路耳机的现有布局不变。

## 启动与打包

先显示菜单栏入口，在后台读取型号目录，首次打开面板时才创建 SwiftUI 视图。型号 ID、名称和别名在加载时建立索引，设备查找复用同一份目录。登录项状态仅在进入设置时读取。启动、打开面板和唤醒时刷新设备列表。蓝牙或音频输出变化时立即刷新，随后按 300 毫秒的间隔合并事件并复查。离线控制通道仍可按需重连。连接确认后显示弹窗，电量到达后在原弹窗更新。

发行包仅包含应用、型号/EQ 紧凑 JSON、无损压缩图标和许可。原始 vivo 表保留在 `docs/reference/`；诊断预览与硬件演练入口仅编入 debug 构建。蓝牙协议握手等待、请求超时和设备响应确认保持协议要求。

Sony uses an independent MDR V1/V2 session over model-specific RFCOMM services. The session verifies the protocol table, device-reported identity and advertised functions before querying or controlling a profile. Requests wait for both transport completion and a matching ACK/response; reply and notification ACKs share a serialized writer. Timeouts and cancellations retire the connection to prevent late one-bit sequence traffic from satisfying later requests. Noise writes preserve freshly read parameters and require settled readback. Sony battery subtypes distinguish single, left/right and case readings, including threshold-bearing variants.

## 0.5 新品牌后端

`SamsungSession`、`GoogleSession`、`BoseSession`、`NothingSession` 各自选择消息、解析字段和验证回读，共享 `ControlChannel` 的请求/发送生命周期。没有请求编号的协议超时后关闭会话；Google 的只读路由探测允许按唯一调用编号丢弃迟到回复。BLE BMAP 分包保留 ATT 通知边界，OPPO BLE 的原封包保持不变。

`ExpansionModels.json` 独立保存 0.5.0 新增的 16 款，既有 212 条目录保持原字节。Sony 由明确 V1/V2 型号配置选择服务、握手、功能键与消息布局；两代同编号命令不能互用。新品牌不接受手动型号覆盖，不将 OPPO 能力键直接用作线命令。

## Windows / Linux 项目型号扩展

`DesktopModels.json` 另存 39 款，原有资源不改写。`ControlTransportFactory` 供应用和诊断入口共同选择型号的传输；Soundcore 优先匹配厂商 SDP UUID 掩码，QC35 兼容 BMAP/SPP，JBL 两款耳塞使用确定的 BLE 特征，770NC 使用独立 RACE 通道。

`SoundcoreSession`、`SennheiserSession`、`JBLSession` 各自编解码和回读。Soundcore 按产品布局保留 HearID/空间状态及 EQ 所需附加字段；Sennheiser 以设备回复的 EQ 频点和范围编辑，设备列表用协议索引而非伪造地址。两者自定义 EQ 在界面使用独立槽位 254，避免与预设 0 混淆。可用开关、EQ 和多设备操作经 `DeviceSession` 转发到品牌后端。

Nothing 新增七款由 `NothingVerifiedTransport` 先读取标准 Fast Pair 产品 ID，不发送 Fast Pair 控制命令；核对后关闭该链路再打开 Nothing 专用控制服务。序列号配置回复只作可选唤醒，不作为未经确认的 SKU 映射。原有四款身份与 CRC 规则保持独立。

Samsung 初代使用 FE/EE 帧和独立服务；新旧状态按型号解析。Bose QC35 独立使用旧版降噪寄存器。固件和功能边界见[型号扩展说明](DESKTOP_EXPANSION.md)。

## Xiaomi / Redmi 精确型号

`XiaomiModels.json` 保存 17 个型号。12 款支持 MMA 控制，1 款通过 BLE 只读，4 款由 `XiaomiBatterySession` 按已连接设备地址读取系统电量。`XiaomiFrameCodec` 检查帧长、帧尾和 TLV。端点、服务、配置 ID 和认证方式由 `XiaomiProfile` 指定。需要认证时，`XiaomiCommandAuth` 必须完成 50/51 双向交换，失败即结束会话。

`XiaomiSession` 串行写入，以新回读或指定通知确认设置。探测超时后丢弃迟到的响应，后续刷新可重试。手势修改保留另一耳及未知记录，自定义 EQ 受设备范围和选中状态约束。

Xiaomi Buds 4 Pro 使用电量掩码请求 DeviceInfo。该响应可省略身份 TLV，若返回则必须匹配 VID `0x2717` 和 PID `0x5035` 或 `0x503B`。降噪模式和强度一起写入，手势整表写入，空间音频写 `0x001D`、读 `0x001E`。固件 2.5.7.4 的贡献者报告及全球版验证边界见 [Xiaomi 支持](XIAOMI_SUPPORT.md)。
