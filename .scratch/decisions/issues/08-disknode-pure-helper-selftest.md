# 抽出 diskNode 纯函数并为新引擎 API 补 selftest 断言

Type: task
Status: resolved

## 问题

票 #02 给引擎加了公共 API `DiscReader.eject(bsdName:)` 和一段纯逻辑（节点归一化），但 selftest 一条断言都没加，项数仍是 90。AGENTS.md 要求：纯函数改动必须同步 selftest 断言（`AGENTS.md:45`），`swift build && swift run selftest` 是唯一验证链（`AGENTS.md:20`）。两张票文档里「selftest 90 项全绿」的说法没有在 diff 中留痕。

## 背景

同一段「把 `disk4` / `/dev/disk4` 归一成 `/dev/disk4`」的逻辑现在有三份写法：

- `Sources/CastBurnEngine/DiscReader.swift:432`：`bsdName.hasPrefix("/dev/") ? bsdName : "/dev/\(bsdName)"`（新增，在 `eject`）
- `Sources/CastBurnEngine/DiscReader.swift:417` 附近：`unmountDisk` 里同款
- `Sources/CastBurnEngine/DiscReader.swift:393` 附近：`mountPoint` 里 `replacingOccurrences(of: "/dev/" ...)` 的变体

## 要做的

1. 新增纯函数 `DiscReader.diskNode(bsdName: String) -> String`（或等价签名），三处调用统一改用它。
2. 在 `Sources/selftest/main.swift` 加断言，覆盖：
   - `disk4` → `/dev/disk4`
   - `/dev/disk4` → `/dev/disk4`（幂等）
   - `/dev/rdisk4` → 保持或按约定处理（先定语义，再断言）
   - 空串 / 异常输入的既定行为
3. 同步更新 AGENTS.md 里的 selftest 项数（90 → 新值），并更新「已完成」相关描述。
4. 验收：`swift build && swift run selftest` 退出码 0，项数增加；三处旧写法全部消失（`grep -n 'hasPrefix("/dev/")'` 只剩 helper 内部）。

## Answer（2026-12-05）

- 新增纯函数 `DiscReader.diskNode(bsdName:)`：`disk4` → `/dev/disk4`、已有 `/dev/` 前缀幂等、`rdisk` 原始设备保持原样；`mountPoint` / `unmountDisk` / `eject` 三处统一调用。
- selftest 加 4 项断言（含空串既定行为 `"/dev/"`），项数 90 → 94；AGENTS.md 当前项数同步。
- `deviceShortName` 里的 `hasPrefix("/dev/")` 是提取短名（`rdisk`→`disk`）的另一语义，保留，不属于三处重复。
- 验收：`swift build && swift run selftest` 全绿；`grep 'hasPrefix("/dev/")'` 只剩 helper 与 deviceShortName 两处。
