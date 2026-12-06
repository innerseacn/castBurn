# ADR-0002: 不在 1s 轮询下面加「盘快照」接缝

Status: Accepted (2026-12-06)

## Context

架构评审候选 #6 提出：`AppModel` 每 1.0s 的 `Timer.scheduledTimer` → `tick()`（`Sources/castburn/CastBurnApp.swift:61`）直接调 `DiscProbe.devices()`，「哪些设备、哪张盘」只有一个来源（CDBOW 探针），所以建议加一层快照接缝（协议 + CDBOW 适配器 + 脚本化假快照），再把 app 自己的状态迁移跑进测试。

轮询里确实有该被钉住的规矩，而且现场很硬：烧录中光驱会重新枚举（`/dev/disk4`→`/dev/disk5`，节点变只读，`DiscRecording` 与 `drutil` 同时看不到设备，坑 19），卡死与恢复手段是坑 24/25 整条链。「烧录中设备消失了界面该怎么办」目前没有任何断言。

但**接缝这条路买不到测试**：`AppModel` 在 GUI 目标里，`selftest` 只依赖 `CastBurnEngine`（`Package.swift`，见 AGENTS.md「架构易错点」）——假快照适配器写出来也进不了那条验证链，除非把整个 `AppModel` 搬进引擎，那是把 SwiftUI 状态对象连根拔起，代价远超收益。

## Decision

不加 `DriveSource` 之类的协议接缝。改成把轮询里的**两条纯规矩**搬进引擎，并让它们成为测试面：

- `Sources/CastBurnEngine/DriveWatch.swift`
  - `reconcile(devices: [DeviceInfo], previous: DeviceInfo?) -> Selection`：跟哪台设备 + 显示什么盘状态（含按显示名跟重枚举后的新节点）。
  - `outcome(_ progress: BurnProgress, statusSummary: String) -> BurnOutcome?`：烧录终态给用户的那一行（含「── 原始状态 ──」块的有无）。
- GUI 的 `refreshDevices()` / `tick()` 退成调用方；`DeviceInfo` 加 public init，好让测试能造快照。
- 12 条断言（selftest 171 → 183）。

「脚本化第二适配器」的作用由**纯函数本身就够**：`reconcile` 的入参就是任意快照数组，测试要喂什么序列都行——不需要为了「第二个适配器」付一层协议。

## Consequences

- 轮询的**时序**（1s 一次、烧录结束再刷一次、设备消失时 `burn` 保留）仍无自动化断言，只有真机手测；GUI 目标不在测试链里这一点不变。
- 将来若真出现第二个快照来源（例如读盘浏览器或 probe 也要走同一套选择规矩，或 `AppModel` 的状态机搬进引擎），再来取代本 ADR——届时接缝才有第二个适配器、才算真的。
- 术语见 `GLOSSARY.md` 的「设备快照」与「烧录结果」。
