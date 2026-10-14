# castBurn

把文件**追加**到光盘的 macOS 工具（Swift + [DiscRecording](https://developer.apple.com/documentation/discrecording)；本仓旧称 CDBOW）。
单一动词：拖入文件 → 拷贝到光盘。只能追加，不能删除已刻文件。

规格：[`docs/specs/castburn-v1.md`](docs/specs/castburn-v1.md)

## 运行

```bash
swift build                       # 构建
swift run castburn                  # 运行 GUI（终端进程，SwiftUI WindowGroup）
swift run selftest                # 自测（纯函数断言，无需光驱，退出码 0/1）
swift run castburn-probe          # 诊断 CLI：探测光驱与盘状态（调试用）
```

## 已知行为（真机实测，HL-DT-ST GT33N + open multi-session DVD）

- CDBOW 对「已刻但未关闭」的盘会同时报告 `mediaIsBlank=true` 与 `mediaIsAppendable=true`，
  引擎按 `mediaAppendable` 优先分类为可追刻（`DiscStatus.classify`，有自测覆盖）。
- 刻录进度：该驱动器在 burning 阶段报告 `percent = -1`（不回报百分比），GUI 已钳制到 0，
  只能看到阶段（准备/刻录/校验/完成），看不到具体百分比。
- 追刻失败时 GUI 会展示 CDBOW 原始状态字典（`BurnOperation.statusSummary()`）便于诊断。

## 仓库结构

```
Sources/
  CastBurnEngine/   引擎封装（盘探测、状态分类、CDBOW 刻录操作）
  castburn/         SwiftUI GUI
  castburn-probe/   诊断 CLI
  selftest/         自测可执行目标（本机 CLT 无 XCTest/swift-testing，故不用 SPM testTarget）
docs/
  specs/            产品规格
  agents/           工程技能配置（issue tracker / triage labels / domain docs）
  research/         调研笔记
```
