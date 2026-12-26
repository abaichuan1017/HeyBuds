# HeyBuds 1.4 · 型号与功能 / Device support

[全部型号 / Catalog](SUPPORTED_DEVICES.md) · [适配助手 / Helper](ADAPT_DEVICE.md) · [参考项目 / Sources](UPSTREAM.md#14-device-references)

下表列出新增的 29 条目录记录。三态指关闭、降噪和通透。每项功能都取决于型号、固件和耳机的实际响应。此处记录的是软件已接入的范围，仍需逐款在 HeyBuds 上验证。

These 29 catalog additions cover different levels of support. Three modes means Off, ANC and Transparency. Features depend on model identity, firmware and valid readings. Hardware acceptance in HeyBuds is pending.

| 型号 / Model | 已接入及限制 | Scope and limits |
| --- | --- | --- |
| OnePlus Buds Pro 4 | 电量、降噪与强度、通透、自适应、双连开关 | Battery, noise modes and levels, adaptive, multipoint |
| OnePlus Buds Clip | 电量、双连，无降噪 | Battery and multipoint, no ANC |
| OPPO Enco Buds3s | 识别与电量，只读 | Identification and battery only |
| realme TechLife Buds T500 Pro | 067852 只读，独立于已收录的 T500 Pro | Read-only 067852 variant. Separate from the original T500 Pro |
| HUAWEI FreeBuds 7 | 电量、三态、双连、预设、低延迟、佩戴检测。与 7i 分开 | Battery, three modes, multipoint, presets, low latency, wear sensing. No depth selector |
| HUAWEI FreeBuds 6 | 电量、降噪与强度、关闭、预设、低延迟、佩戴检测。暂不开放通透 | Battery, ANC and levels, Off, presets, latency and wear sensing. No Transparency control |
| HONOR Earbuds X10 Pro | SCT-T10C，电量、三态、强度及独立双连开关 | Battery, three modes, levels and model-specific multipoint |
| HONOR Earbuds S2 | SCT-T10，电量、三态和强度 | Battery, three modes and levels. No multipoint control |
| HONOR CHOICE Earbuds X5s Pro | 仅尝试接收设备主动上报的电量，可能无读数。无写入 | Passive battery reports only. May receive no data. No writes |
| 漫步者·花再 Free Pro | 仅匹配完整名称。电量、降噪或环境声、预设、游戏，无关闭档 | Full name required. Battery, ANC or Ambient, presets and gaming. No Off mode |
| EDIFIER W830NB | 电量、噪声模式与强度、环境声等级、预设和场景 | Battery, noise modes and levels, ambient level, presets and scenes |
| EDIFIER W200BT Plus | 电量、预设，独立于 W200BT，无降噪 | Battery and presets. Separate profile without ANC |
| ROSE Ceramics MK2 | 左右耳及盒电量、固件、三态、强度、抗风噪、EQ、游戏 | Bud and case levels, firmware, three modes, levels, wind, EQ, gaming |
| QCY Crossky C50S | 左右耳及盒电量、固件、游戏、空间音效、提示音量。盒为 0 时隐藏 | Bud and case levels, firmware, gaming, spatial sound, prompt volume. No ANC or multipoint |
| QCY MeloBuds Pro | 独立核对型号，电量、三态、游戏 | Battery, three modes, gaming. Separate from C50S |
| Sony WF-C710N | 电量与三态 | Battery and three modes |
| Sony WF-C510 | 电量、环境声和关闭 | Battery, Ambient and Off |
| Sony WF-C500 | 仅左右耳电量 | Left and right battery only |
| Bose QuietComfort Headphones / QuietComfort Earbuds | 分别核对 4075 / 402F，整机电量、安静和感知 | Aggregate battery, Quiet and Aware with distinct product IDs |
| Bose Noise Cancelling Headphones 700 | 4024，整机电量、0–10 级调节 | Aggregate battery, subscribed 11-step noise control |
| EarFun Air Pro 4+ | 固件 1.3.7，电量、三态、游戏。更改双连会重启耳机，只读 | Firmware 1.3.7, battery, three modes, gaming. Multipoint is read-only because changes restart the earbuds |
| Bowers & Wilkins Px8 S2 | 电量、充电、三态。要求唯一匹配的在用音频设备和蓝牙服务 | Battery, charging and three modes. Requires a unique live audio and BLE match |
| Soundcore Space 2 / Liberty 4 | 分别核对 D1402 / A3953，电量、固件、三态和双连 | Separate layouts for battery, firmware, three modes and multipoint |
| Baseus Bass BP1 Pro ANC | 电量及可重复读回的三种预设 EQ。暂不开放降噪 | Battery and three EQ presets with repeatable readings. No ANC control |
| Baseus Bass BP1 Ultra | 电量、三态、游戏 | Battery, three modes, gaming |
| Baseus Bass BC1 / Bowie MC1 | 电量及可读的游戏开关，BC1 不显示盒电量。无降噪 | Battery and reported game switch. No ANC. BC1 omits the case |

## 已收录型号 / Existing devices

| 型号 / Model | 变更 | Changes |
| --- | --- | --- |
| [Redmi Buds 4 Pro](XIAOMI_SUPPORT.md#redmi-buds-4-pro) | 型号与电量核对后开放三态、强度和自适应 | Three modes, levels and adaptive on verified identity and battery |
| [REDMI Buds 8 Pro](XIAOMI_SUPPORT.md#redmi-buds-8-pro) | 优先读取空间音频实际状态，固定模式仍待复测 | Revised spatial readback. Fixed mode needs device confirmation |
| Galaxy Buds3 / 4 / 4 Pro | 3 和 4 支持通透，4 增加自适应，4 Pro 独立调整环境音量。未知模式保留电量 | Ambient on 3 and 4, adaptive on 4, ambient volume on 4 Pro. Unknown modes preserve battery |
| Pixel Buds Pro / Pro 2 | 两代双连，二代自适应 | Multipoint on both, adaptive on Pro 2 |
| JBL TUNE230NC TWS | 电量及独立 TalkThru 对话模式 | Battery and separate TalkThru |
| CMF Buds Pro 2 | B195 变体只读，保留 B172 的身份及校验规则 | B195 is read-only. B172 keeps its own identity and checksum checks |
| vivo TWS 5 | 可用时通过 BLE 读取电量、切换三态，核对主机列表后切换设备 | BLE fallback for battery, three modes and validated host switching. No inferred multipoint toggle |
| EDIFIER W820NB | 游戏及可读取的环境声等级 | Gaming and reported ambient levels |
| HUAWEI FreeBuds 3 / 5i / Pro 4 | 3 查电量，5i 响应能力请求，Pro 4 恢复三态回读 | Battery on 3, device-initiated capability exchange on 5i, three-mode readback on Pro 4 |
| HUAWEI FreeBuds 7i / FreeClip / FreeBuds 4E / 5 | 7i 和 FreeClip 增加双连与低延迟，FreeClip 增加佩戴检测，后三款补充 EQ 预设 | Multipoint and low latency on 7i and FreeClip, wear sensing on FreeClip, EQ presets on FreeClip, 4E and 5 |

## OPPO / OnePlus / realme

下表按目录 ID 列出 40 条已有配置的改动。固件未报告相关能力或状态时，部分开关不会出现。共享产品 ID 需结合准确的型号名称判断。身份冲突时保留只读。查找耳机前请先摘下耳机。

These 40 existing profiles have model-specific changes. Features require the corresponding device capabilities and state. Shared IDs require a matching model name. Ambiguous variants stay read-only. Take the earbuds out before using Find.

| 目录 ID / ID | 型号 / Model | 改动 / Changes |
| --- | --- | --- |
| `065414` | OnePlus Buds 4 | 抗风噪 / wind · 游戏 / gaming |
| `061014` | OnePlus Buds Z2 | 游戏 / gaming |
| `050C14` | OnePlus Bullets Wireless Z2 ANC | 游戏 / gaming |
| `062414` | OnePlus Nord Buds 2 | 游戏 / gaming |
| `062C14` | OnePlus Nord Buds 2r | 游戏 / gaming |
| `065014` | OnePlus Nord Buds 3 | 游戏 / gaming |
| `064414` | OnePlus Nord Buds 3 Pro | 游戏 / gaming |
| `065854` | OnePlus Nord Buds 3r | 游戏 / gaming |
| `065C10` | OPPO Enco Air3 Pro | 游戏 / gaming |
| `067010` | OPPO Enco Air3i | 游戏 / gaming |
| `062410` | OPPO Enco Buds | 游戏 / gaming · 查找 / find |
| `064810` | OPPO Enco Buds2 | 游戏 / gaming |
| `066010` | OPPO Enco Free3 | 游戏 / gaming |
| `06EC10` | OPPO Enco X4 | 查找 / find |
| `060812` | realme Buds Air 3 | 游戏 / gaming · 双连 / multipoint · 佩戴 / wear |
| `061812` | realme Buds Air 3 Neo | 游戏 / gaming |
| `061012` | realme Buds Air 3S | 预设 EQ / EQ presets |
| `062012` | realme Buds Air 5 | 降噪档位 / ANC levels · 抗风噪 / wind · 游戏 / gaming · 预设 EQ / EQ presets |
| `061C12` | realme Buds Air 5 Pro | 降噪档位 / ANC levels |
| `8CD10F` | realme Buds Air Pro | 降噪 / ANC · 游戏 / gaming |
| `063412` | realme Buds Air6 | 降噪档位 / ANC levels · 抗风噪 / wind · 游戏 / gaming · 双连 / multipoint · 预设 EQ / EQ presets |
| `063012` | realme Buds Air6 Pro | 降噪档位 / ANC levels · 抗风噪 / wind · 空间音效 / spatial · 游戏 / gaming · 双连 / multipoint · 预设 EQ / EQ presets |
| `064812` | realme Buds Air7 | 降噪档位 / ANC levels · 抗风噪 / wind · 空间音效 / spatial · 游戏 / gaming · 双连 / multipoint · 预设 EQ / EQ presets |
| `064C12` | realme Buds Air7 Pro | 降噪档位 / ANC levels · 抗风噪 / wind · 空间音效 / spatial · 游戏 / gaming · 双连 / multipoint · 预设 EQ / EQ presets |
| `066812` | realme Buds Air8 | 降噪档位 / ANC levels · 抗风噪 / wind · 空间音效 / spatial · 游戏 / gaming · 双连 / multipoint · 预设 EQ / EQ presets |
| `066C12` | realme Buds Air8 Pro | 降噪档位 / ANC levels · 空间音效 / spatial · 游戏 / gaming · 双连 / multipoint |
| `065C12` | realme Buds Clip | 空间音效 / spatial · 预设 EQ / EQ presets |
| `060C12` | realme Buds Q2s | 佩戴 / wear |
| `064412` | realme Buds T01 | 手势 / gestures |
| `061412` | realme Buds T100 | 游戏 / gaming |
| `062812` | realme Buds T110 | 游戏 / gaming · 手势 / gestures |
| `065452` | realme Buds T200 | 降噪 / ANC · 空间音效 / spatial · 游戏 / gaming · 双连 / multipoint · 预设 EQ / EQ presets |
| `065052` | realme Buds T200 Lite | 游戏 / gaming · 双连 / multipoint · 预设 EQ / EQ presets |
| `065852` | realme Buds T200x | 降噪 / ANC · 游戏 / gaming · 双连 / multipoint · 预设 EQ / EQ presets |
| `062412` | realme Buds T300 | 降噪 / ANC · 空间音效 / spatial · 游戏 / gaming · 预设 EQ / EQ presets |
| `063C12` | realme Buds T310 | 降噪档位 / ANC levels · 抗风噪 / wind · 空间音效 / spatial · 游戏 / gaming · 双连 / multipoint · 预设 EQ / EQ presets |
| `067052` | realme Buds T500 | 游戏 / gaming · 预设 EQ / EQ presets |
| `066452` | realme Buds T500 Pro | 抗风噪 / wind · 空间音效 / spatial · 游戏 / gaming · 双连 / multipoint · 预设 EQ / EQ presets |
| `050812` | realme Buds Wireless 3 | 降噪 / ANC · 空间音效 / spatial · 游戏 / gaming · 双连 / multipoint · 预设 EQ / EQ presets |
| `051412` | realme Buds Wireless 5 ANC | 降噪档位 / ANC levels · 抗风噪 / wind · 空间音效 / spatial · 游戏 / gaming · 双连 / multipoint · 预设 EQ / EQ presets |
