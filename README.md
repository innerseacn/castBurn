# castBurn

把文件**追加**到光盘的 macOS 工具（Swift + [DiscRecording](https://developer.apple.com/documentation/discrecording)；本仓旧称 CDBOW）。
单一动词：拖入文件 → 拷贝到光盘。只能追加，不能删除已刻文件。

规格：[`docs/specs/castburn-v1.md`](docs/specs/castburn-v1.md)

## 运行

```bash
swift build                       # 构建
swift run castburn                  # 运行 GUI（终端进程，SwiftUI WindowGroup）
swift run selftest                # 自测（78 项纯函数断言，无需光驱，退出码 0/1）
swift run castburn-probe devices  # 探测光驱与盘状态（调试用）
./scripts/package-app.sh          # 打包 dist/castBurn.app（release + ad-hoc 签名，可双击运行）
```

## 读盘（绕过 macOS「只挂第一个 session」）

write-once 盘追刻后 macOS 只挂出第一个 session（`docs/research/multi-session-udf-macos.md`）。

读真盘的传输链：**`readcd` dump 已用区 → 临时镜像 → `xorriso` 读镜像**。
原因（2026-10-17 实测）：Homebrew 的 xorriso 在 macOS 是 sg-dummy 编译（libburn 无 Darwin MMC
后端，`xorriso -devices`：`No MMC transport adapter is present`），且 `/dev/diskN` 普通用户不可读；
readcd 走 IOKit 用户权限即可。临时镜像在 `~/Library/Caches/dev.castburn/`
（按盘 + 已用长度缓存，追刻后会重建）。也可直接对镜像文件读（fixture/导出件），不需要驱动器：

```bash
swift run castburn-probe disc-tree                      # 列 session + 最新 session 目录树（设备先 dump）
swift run castburn-probe disc-tree --session 2          # 看指定 session
swift run castburn-probe disc-tree --extract /sub /tmp  # 导出盘内路径（保留目录结构）
swift run castburn-probe disc-tree --indev x.iso         # 直接读镜像文件
swift run castburn-probe devaddr                         # 诊断：dev= 地址派生 + INQUIRY
experiments/make-ms-fixture.sh                          # 造一个 3-session 的测试镜像（无需光驱）
```

GUI 里「浏览光盘内容…」打开读盘浏览器：session 切换器（缺省最新）、面包屑路径、
多选导出、dump 进度；有挂载卷时提示解挂，读取失败会自动解挂并重试一次；
开发钩子 `CASTBURN_INDEV=<镜像|设备>` 可对着 fixture 调 UI
（`experiments/run-gui-bundle.sh CASTBURN_INDEV=... CASTBURN_OPEN_BROWSER=1`）。

**真机验收（2026-10-19）**：真刻录盘（DVD-R，xorriso 写入，1 个数据 session / 3 个 xlsx / 371MB）——
`readcd` dump 190112 扇区（371MB）→ `disc-tree` 列出 session 1 三文件（大小/时间正确）→
GUI 浏览器同样列出 → 导出选中项到 `~/Documents`，导出件 `unzip -t` 无错。
两个曾导致读盘失败的坑已修：设备路径不再被当成镜像文件直接交给 xorriso；
写盘上「预留未写」的空 track 不再被算进已用长度（否则会要求读完 4.71GB 而失败）。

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
