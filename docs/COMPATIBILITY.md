# 兼容性与验证边界

## 品牌范围

| 后端 | 目录记录 | 实现范围 |
| --- | --- | --- |
| OPPO / OnePlus / realme | 142 个产品 ID，分别为 58 / 34 / 50 | RFCOMM / BLE、电量、降噪、EQ、空间与游戏音效、多设备 |
| vivo / iQOO | 43 个显示型号，保留 87 条原始配置与项目代号 | GAIA、电量、佩戴、固件、降噪、EQ、游戏、空间音频、查找、多设备 |
| HUAWEI / HONOR | 32 个型号路由及别名 | 华为 26 款、荣耀 6 款，含仅尝试接收电量的 X5s Pro |
| Xiaomi / Redmi | 17 个精确型号及 1 条系列规则 | 12 款提供 MMA 控制，5 款仅读取基础信息和电量，旧系列后端独立保留 |
| EDIFIER | 5 个型号及 1 条系列规则 | 型号专用的电量、降噪、环境声、EQ 及游戏模式 |
| Sony | 15 个型号 | MDR V1/V2、电量、降噪与设备允许的通透参数 |
| Samsung | 13 个型号 | 新旧两代帧、电量、按型号开放噪声模式与预设 EQ |
| Google | 2 个型号 | Maestro 电量、降噪、预设 EQ、双连开关 |
| Bose | 8 个型号 | BMAP 电量、按代际开放降噪或模式控制 |
| Nothing / CMF | 11 个型号 | 专用控制服务、型号核对、电量、噪声模式及预设 EQ |
| Soundcore | 9 个型号 | 型号独立布局、电量、降噪、预设/自定义 EQ，部分型号双连 |
| Sennheiser | 2 个型号 | GAIA、电量、降噪、EQ、佩戴、设备列表；写入受固件限制 |
| JBL | 3 个型号 | BLE / RACE 降噪，Wave Buds 2 和 TUNE230NC TWS 电量 |
| ROSE | 1 个型号 | Ceramics MK2 电量、噪声模式、抗风噪、EQ、游戏模式 |
| EarFun | 1 个型号 | Air Pro 4+ 电量、噪声模式、游戏模式，双连只读 |
| QCY | 2 个型号 | 电量、游戏模式，C50S 空间音效及提示音量，MeloBuds Pro 降噪及通透 |
| Bowers & Wilkins | 1 个型号 | Px8 S2 电量及噪声模式 |
| Baseus | 4 个型号 | 电量及按型号开放的噪声模式、游戏模式或预设 EQ |

目录共 313 条记录，包含产品 ID、显示型号和系列规则。收录不代表已通过实机验证。逐组功能和来源见 [1.4 型号变更](DEVICES_1_4.md)、[桌面项目扩展](DESKTOP_EXPANSION.md)和 [Xiaomi / Redmi 支持](XIAOMI_SUPPORT.md)。完整名称见[型号清单](SUPPORTED_DEVICES.md)，机器可读目录可运行 `swift run heybuds-probe catalog` 生成。

原始资源与指纹见[上游来源](UPSTREAM.md)。vivo 原表保留在 `docs/reference/VivoDeviceModels.json`，归一化目录保留所有 `sourceEntries`；华为能力来自 `HuaweiModels.cs`。导入工具为 `scripts/import-brand-models.py`。

从 0.6.3 起，未适配的蓝牙音频设备可以使用系统蓝牙名称显示连接和断开提醒。macOS 提供对应输出的可写音量时，可在弹窗和主面板调节。Apple / Beats 的品牌功能仍由 macOS 管理。

型号识别依赖设备实际提供的资料。OPPO 系列读取产品 ID，Galaxy Buds 优先读取三星服务记录。0.6.4 增加了 Sony、Bose 的蓝牙 Device ID 映射、Nothing／CMF 的 Fast Pair 型号识别和 MOMENTUM 4／5 的只读型号查询。华为、vivo 等机型缺少可核实的型号标识时仍需名称辅助匹配，改名后可能只能使用系统音频功能。部分低功耗蓝牙连接还需要名称来匹配所选耳机。界面始终使用 macOS 蓝牙名称。

## 本机适配

[HeySound Helper](ADAPT_DEVICE.md) 配合 HeyBuds 2.0，可为目录外的耳机保存本机配置，并沿用旧版助手已保存的配置。下表列出允许检测的范围。具体项目取决于设备回报和双向验证结果，不计入已收录型号。

| 设备开放的服务 | 可尝试的功能 |
| --- | --- |
| OPOv1，经典蓝牙或 BLE | 电量、佩戴、编解码器、固件、降噪与通透、EQ、空间音频，以及设备支持的佩戴检测、游戏模式、人声增强、双设备连接、自动接听、长续航 |
| vivo GAIA 4 | 电量、佩戴、固件、降噪与通透、佩戴检测、游戏模式、部分 EQ 预设及空间音频 |
| 漫步者专用服务 | 电量、降噪与通透 |
| Google Maestro | 电量、固件、降噪与通透、部分 EQ 预设 |
| JBL Protocol 3 BLE | 降噪与通透 |
| 标准蓝牙电量或音量服务 | 单一电量读数或输出静音 |
| Fast Pair 消息流 | 仅显示能读到的电量、固件和听音模式 |

仅有通用串口或音频服务时，不推断厂商协议。不会尝试固件更新、取消配对或绕过设备认证。每次重连都会核对当前可读状态。此前验证过的功能如果不再可读，就会暂停显示对应开关。

## OPPO Enco X4

- 产品 ID `06EC10`，别名 `OPPO Enco Bohr`；配置来自 [EncoDeck](https://github.com/TIANLI0/EncoDeck)，具体提交与指纹见[上游来源](UPSTREAM.md)。
- 已接入关闭、通透、自适应及智能／深度／中度／轻度降噪、5 个 EQ 预设和 10 段自定义 EQ；既有空间、游戏音效及多设备功能按配置与有效回读开放。
- 自适应使用父级模式，不单独提供“更少／标准／更多噪音”档位。开启空间音频前，必须读到 Hi-Res 已关闭；可先在手机端关闭 Hi-Res 后刷新。
- 本次验证包含上游公开帧重放和模拟会话；未在 HeyBuds/macOS 上完成 X4 实机验收。EncoDeck 的 Windows 实机报告不等于本应用的实机结果。

## Sony

- WF-C500 仅读取左右电量。WF-C510 提供环境声和关闭，WF-C710N 提供降噪、环境声和关闭。三款均核对 MDR 型号。
- WH-1000XM3/WH-1000XM4 使用 MDR V1；其他已列型号使用 V2，包括 WF-1000XM4。先核对服务、协议握手、型号与功能，再开放控制；不能手动覆盖成另一型号。RFCOMM 通道来自对应 SDP 服务。
- 其他型号支持电量、关闭/降噪/通透、语音聚焦。除 ULT WEAR 外支持 1–20 级通透强度；ULT 的该字段未确认，不显示强度控件。WF 分左右耳与盒，WH/ULT 使用单电池。
- EQ、DSEE、Speak-to-Chat、查找与多设备管理未接入。新旧型号均须分别完成 HeyBuds/macOS 实机验收。
- WF-C700N 只对已知修复固件 2.0.7 开放降噪写入，2.0.5 与其他/未知固件只读。XM6 在设备报告新格式时保留两字节自适应参数；所有降噪写入先读当前参数再写后回读。

## Samsung

从 0.6.3 起，优先根据三星服务记录中的型号标识选择控制协议。设备未提供该标识时，使用已知型号名称和控制服务辅助匹配。遇到未知或互相冲突的型号标识时，提供系统音频功能。弹窗和主面板显示系统蓝牙名称。

0.6.4 接收握手时和写入期间由耳机主动上报的状态。单次状态查询超时会保留已建立的控制连接。设置值须由相应的新状态确认。

Galaxy Buds2、Buds2 Pro、Buds4 Pro 保留原有功能。新增初代、Buds+、Live、Pro、FE、Buds3、Buds3 Pro、Buds3 FE、Core、Buds4；初代使用独立服务、FE/EE 帧和 EQ 编码。初代/Buds+ 没有 ANC，Live 不开放通透。Buds3 与 Buds4 可用通透，Buds4 可用自适应，Buds4 Pro 增加独立的环境音量。其他噪声模式依型号和有效响应开放。Buds4 Pro 保留自适应及 5 档降噪强度；Buds2/2 Pro 保留触控锁。较新型号共用状态字段不代表完整布局或实机通过；未确认的充电标志不作推断。自定义 EQ 和 OTA 未接入。

## Google

Pixel Buds Pro、Pixel Buds Pro 2 使用 Maestro/Pigweed 控制服务，接入左右耳/盒电量、关闭/降噪/通透和五组五段 EQ 预设。逻辑路由只用只读请求探测，读写由独立 RPC 调用编号匹配。两代提供双连开关，Pro 2 另有自适应模式。任意自定义曲线、其他 Pixel 型号与 Fast Pair 功能暂不开放。

## Bose

QuietComfort Headphones、QuietComfort Earbuds 核对设备标识后提供安静和感知模式。NC 700 使用独立的 0–10 级设置和状态订阅。

QuietComfort 45、QuietComfort Ultra Headphones (2nd Gen)、QuietComfort Ultra Earbuds (2nd Gen) 接入 BMAP 电量、已有 Quiet/Aware 模式及有有效回读的降噪级别。模式从设备完整列表识别，不覆盖自定义模式配置；EQ 未接入。头戴使用专用 SDP 服务；Ultra Earbuds 2 使用已配对链路的安全 BLE 特征和分包格式，不自动修复配对或使用不安全特征。

Ultra Earbuds 2 的组件 1/2 左右映射在固定资料中不一致，因此显示“耳机电量 1/2”，充电盒单列。未知电量保持未知，不由是否入盒推断充电。其他代际或仅名字近似的 Bose 不套用此协议配置。

QC35、QC35 II 使用旧版产品 ID、电量和 ANC 寄存器，开放 ANC 开/关，不具备通透，也不套用 QC45 模式结构。厂商 BMAP 或 SPP 服务的通道均来自 SDP。

## Nothing / CMF

Nothing Ear (a)、Headphone (1)、CMF Buds 2、CMF Buds Pro 2 使用独立型号配置，接入电量及基础降噪/通透。预设 EQ 仅在该型号有明确映射且回读有效时开放；Headphone (1) 使用单电池。CRC 覆盖范围、消息类型及 EQ 范围按型号检查，不以通用 ACK 确认设置。高级 EQ、低延迟、空间音频和多设备控制尚未开放。CMF Buds Pro 2 的 B195 变体仅在原生型号读数有效时读取状态，不开放控制。原有版本的盒电量编号存在资料冲突，暂保持未知。

新增 Ear (1)、Ear (2)、Ear (2024)、Ear (stick)、CMF Buds、CMF Buds Pro、CMF Headphone Pro。通过只读 Fast Pair 产品 ID 核对型号后才打开控制服务；未列产品变体不连接。Ear (stick) 不开放降噪，Headphone Pro 使用单电池，高级 EQ 开启时不覆盖预设。来源与许可边界见 [Nothing 说明](licenses/Nothing.md)。

## Soundcore、Sennheiser、JBL 与 HONOR

新增品牌的型号、功能及固件限制统一列于[桌面项目扩展](DESKTOP_EXPANSION.md)。Soundcore 不覆盖开启中的 HearID/空间音频 EQ；MOMENTUM 5 只对 6.21.5 开放写入，设备列表只读；JBL 暂不开放 EQ，770NC 电量未知。TUNE230NC TWS 可读取电量，并单独显示 TalkThru。HONOR Earbuds 2 系列使用 FreeBuds 4i 配置。X10 Pro、S2 和 X5s Pro 采用独立规则。

以上新增型号均为源码和模拟协议接入，未进行 HeyBuds/macOS 实机兼容性验收。

## Xiaomi / Redmi

控制型号按各自的 MMA 协议选择服务、认证方式和身份校验规则。Redmi Buds 8 Active / 6 Play 不提供 ANC。Redmi Buds 8 Pro 使用 Mac C0 端点的配置回读，6 Lite 以新通知确认降噪。只读型号缺少电量时显示未知，只有总电量时显示单项“耳机”。

[贡献者 shlllshlll](https://github.com/abaichuan1017/HeyBuds/pull/5) 报告在 macOS 27.0 上测试了 Xiaomi Buds 4 Pro（固件 2.5.7.4）。佩戴与入盒状态只读。报告未记录产品 ID，全球版、其他固件及合入后的改动仍待实机验证。Redmi Buds 4 Pro 单独核对 VID、PID 和当前模式，匹配后开放噪声控制，无法确认则保留系统电量。详见[小米支持范围](XIAOMI_SUPPORT.md)。

## 功能限制

- 功能同时受型号、固件、能力位和有效设备响应约束。未知、缺失、过期与真实零值分别处理；未知型号不开放猜测控制。
- T500 Pro 使用 MIT 参考中的独立降噪映射。OPPO 现有短帧单帧负载最多 248 字节，不猜测扩展编码。
- vivo TWS 3e 的强制双连不提供开关；其他 vivo 型号没有使能状态回读时保留未知，不用设备列表推断开关。
- 华为标准 SPP 必须结合型号识别和有效响应，不使用猜测通道。未解释的 MBB 分片不作为设置状态。
- 未验证的小米型号配置字段仍需实机核对；通用 ACK 不视为设置成功。
- OTA、解除配对、健康测量、依赖手机服务及上游未开放的功能不属于当前范围。

## 证据与验收

源码适配代表已移植逻辑；协议测试代表解析器或模拟会话通过；实机通过必须有具体设备、操作和观察结果。三者不能互相替代。当前执行结果见[验证记录](VALIDATION.md)，原有 Air5 Pro 观察不扩展到其他型号或品牌。

实机验收需分别检查身份与电量、设置写后回读、手机同步、入盒重连、睡眠唤醒和真实多设备状态。查找耳机先摘下耳机，单个控制器独占会话。测试不自动解除配对，不访问 OTA，不替用户切换整机睡眠。
