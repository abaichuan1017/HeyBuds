# Xiaomi / Redmi 型号支持

共 17 个精确型号，12 款支持 MMA 控制，5 款仅读取基础信息和电量。可用功能取决于型号、固件和设备的有效响应。

| 型号 | 传输 | 接入范围 |
| --- | --- | --- |
| Xiaomi Buds 4 Pro | RFCOMM FD2D / 小爱 SPP | 电量与充电、降噪（轻/中/深）、通透、6 个 EQ 预设、双连、自动接听、手势、空间音频、查找。佩戴与入盒状态只读 |
| Xiaomi Buds 5 Pro（蓝牙版） | BLE AF00 | 电量、降噪/通透、预设及十段自定义 EQ、手势、双连开关、佩戴检测、空间音频/头部跟踪、查找 |
| Redmi Buds 8 Pro | RFCOMM FD2D | 电量、降噪/通透、预设及十段自定义 EQ、手势、双连开关、佩戴检测、空间音频/头部跟踪、低延迟、查找 |
| Redmi Buds 8 Lite | RFCOMM | 电量、降噪/通透、预设及十段自定义 EQ、手势、双连开关、查找 |
| Redmi Buds 8 | RFCOMM | 电量、降噪/通透、预设及十段自定义 EQ、手势、双连开关、佩戴检测、查找 |
| Redmi Buds 8 Active | RFCOMM | 电量、预设及十段自定义 EQ、手势、双连开关、低延迟、查找；无 ANC |
| Redmi Buds 6 Pro | RFCOMM | 电量、降噪/通透、预设及十段自定义 EQ、手势、双连开关、佩戴检测、空间音频/头部跟踪、低延迟、查找 |
| Redmi Buds 6 Lite | RFCOMM | 电量、降噪/通透、预设及十段自定义 EQ、手势、低延迟；不提供双连、佩戴检测开关或查找 |
| Redmi Buds 6 Play | RFCOMM | 电量、预设 EQ、手势、低延迟、查找；无 ANC、自定义 EQ 或双连 |
| Redmi Buds 5 Pro | RFCOMM | 电量、降噪/通透、预设及十段自定义 EQ、手势、双连开关、佩戴检测、固定空间音频、低延迟、查找 |
| Redmi Buds 5 | RFCOMM | 电量、降噪/通透、预设 EQ、手势、双连开关、佩戴检测、低延迟、查找 |
| Redmi Buds 4 Pro | RFCOMM FD2D | 电量、轻度/均衡/深度降噪、自适应、通透、关闭。身份或状态无法确认时回到系统电量 |
| Xiaomi 耳夹式耳机 M2529E1 | BLE AF00 | 只读电量及可用固件信息 |
| Redmi Buds 6 | macOS 系统上报 | 只读电量及可用固件信息 |
| Redmi Buds 6 Active | macOS 系统上报 | 只读电量及可用固件信息 |
| Redmi Buds 3 | macOS 系统上报 | 只读电量及可用固件信息 |
| Mi True Wireless Earbuds Basic S / TWSEJ05LS | macOS 系统上报 | 只读电量及可用固件信息 |

## REDMI Buds 8 Pro

- [1.3.2 真机反馈](https://github.com/abaichuan1017/HeyBuds/issues/6#issuecomment-7904306051)确认保留配对即可建立控制连接，蓝牙链路恢复后也能重新连接。控制通道来自当次 FD2D 服务查询。降噪关闭时写入 `00 00`，允许耳机在回读或通知中保留原强度。
- [1.3.3 真机反馈](https://github.com/abaichuan1017/HeyBuds/issues/7#issuecomment-7906252618)中，固定空间音频一直读回关闭。1.4 在每次连接时先用 `C4` 读配置 30，再按需尝试 `C4` 和 `C0` 的配置 29。首次有效的读法用于这次连接的后续核对。实机效果待复测。
- 空间音频每次只写一次配置 29。保留已有偏好和环绕标记，只有配置 30 全零且要开启时才采用固定模式 `03` 或头部跟踪 `0B`。明确拒绝时停止，无回执时仍检查新读数。只有开关和跟踪位与目标一致才确认成功。诊断记录读写路径、回执结果、模式核对和连接触发方式。
- 固件来自耳机的 DeviceInfo。左右耳分别排除全零和全 FF 的占位值。没有有效版本时显示「—」。macOS 蓝牙日志中的 `FV` 是系统自己的记录。

## Redmi Buds 4 Pro

仅精确匹配该型号。通过 FD2D 服务确认 VID `5A4D`、PID `EA0E` 或 `EA0F` 及电量。只有主动降噪开启时，强度 `03` 才表示自适应，关闭和通透时忽略缓存的强度。5 Pro 和 6 Pro 的自适应标志不适用于 4 Pro。控制不可用时仍可使用系统上报的电量。

[上游报告](https://github.com/luizchaos/xiaomi-buds-app-mac/pull/4)涉及固件 2.0.2.2。HeyBuds 的实际控制和其他固件仍需真机确认。

## Xiaomi Buds 4 Pro

[贡献者 shlllshlll](https://github.com/abaichuan1017/HeyBuds/pull/5) 报告于 2026-10-31 在 macOS 27.0（26A428）上测试了固件 2.5.7.4 的连接和表列功能。报告未记录产品 ID。全球版、其他固件和合入后的改动仍待实机验证。Redmi Buds 4 Pro 采用独立规则。

- 按型号名匹配，不执行 50/51 认证。DeviceInfo 只请求电量，允许响应中缺少身份 TLV。若有该字段，必须匹配 VID `0x2717` 和 PID `0x5035` 或 `0x503B`（全球版）。[型号来源](licenses/Xiaomi.md)仅为前者列出六个 EQ 预设。
- 电量值 0 按无读数处理。手势写入整表，保留未分配侧的 `0xFF`。自定义 EQ、低延迟和个性化降噪缺少可靠回读，暂不开放。
- 优先选择 FD2D，仅在缺少记录时选择小爱 SPP。打开失败后不改试其他通道。双连时如遇超时，可先退出手机端耳机应用再重试。

## 连接与功能边界

- 精确匹配型号名或已知别名，按配置校验设备身份。手动选型不能绕过检查。Wi-Fi 版 Buds 5 Pro、6 Pro 电竞版及名称近似的未列型号不套用这些配置。旧系列识别独立保留。
- RFCOMM 只查询明确的小米服务 UUID，并从其 SDP 记录取得通道；不复用源项目的固定通道，也不扫描端口。Buds 5 Pro 和耳夹只使用 AF00 / AF07 / AF08 BLE 控制特征。
- 需要认证的型号执行完整双向 50/51 认证；失败即结束会话。8 Pro 的 Mac C0 端点和 6 Lite 按各自公开协议采用直接读取。耳夹不发送会阻断其后续响应的认证命令。
- 8 Pro 使用公开 Mac 抓包对应的 C0/F2 降噪写入，保留本会话已读到的各模式强度；初次选择未观察过的模式采用已记录的第一个档位。此轮不新增强度或智能降噪界面。6 Lite 只以写入后新收到的模式通知确认降噪。
- 预设、空间音频、低延迟、双连和佩戴开关均需新回读确认。手势只提供该型号允许的动作，修改一耳时保留另一耳及未知记录。自定义 EQ 使用设备报告的范围，且仅在自定义预设已选中时编辑。
- 开始查找前重新读取佩戴状态，任一耳佩戴时拒绝响铃。Xiaomi Buds 4 Pro 以新回读确认双耳响铃，已读到查找配置的会话在后续读取失败时仍可请求停止。其他型号只报告请求已发送。
- 系统电量只读取当前已连接、地址一致的设备；只上报总电量时显示一项“耳机”，不虚构左右耳和盒电量，不读取未连接设备的历史条目。

## 来源与验收

固定版本、文件指纹及许可边界见 [Xiaomi 来源](licenses/Xiaomi.md) 和 [upstream-sources.json](upstream-sources.json)。[软件测试](VALIDATION.md)覆盖公开报文、认证向量、模拟会话和系统电量匹配。其他型号仍需逐款验证服务发现、电量、设置、手机同步、入盒重连和睡眠唤醒。

The 17 profiles include 11 MMA control profiles and 6 read-only profiles. A contributor tested Xiaomi Buds 4 Pro firmware 2.5.7.4 on macOS 27.0. The global variant, other firmware and the remaining models still need hardware testing.
